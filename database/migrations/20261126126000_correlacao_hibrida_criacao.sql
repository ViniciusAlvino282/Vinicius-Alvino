
alter table public.operacoes_criacao_grupo_whatsapp
  add column referencia_criacao text unique,
  add column nome_enviado text,
  add column conta_criacao text,
  add column ambiente_criacao text,
  add constraint criacao_correlacao_formato check (
    (referencia_criacao is null and nome_enviado is null and conta_criacao is null and ambiente_criacao is null)
    or (referencia_criacao is not null and nome_enviado is not null and conta_criacao is not null
      and ambiente_criacao is not null and referencia_criacao ~ '^[0-9A-HJKMNP-TV-Z]{16}$'
      and right(nome_enviado, 22) = ' [MG-' || referencia_criacao || ']'
      and octet_length(nome_enviado) <= 100 and conta_criacao ~ '^[0-9]+@(s[.]whatsapp[.]net|lid)$'
      and ambiente_criacao in ('PRODUCAO','INTEGRACAO','SIMULACAO'))
  );

create table public.investigacoes_criacao_whatsapp (
  id uuid primary key default gen_random_uuid(),
  operacao_id uuid not null references public.operacoes_criacao_grupo_whatsapp(id),
  executor_id uuid not null,
  ambiente text not null check (ambiente in ('PRODUCAO','INTEGRACAO','SIMULACAO')),
  referencia text,
  registrado_em timestamptz not null default clock_timestamp(),
  resultado text not null,
  evidencias jsonb not null
);
alter table public.investigacoes_criacao_whatsapp enable row level security;
-- Revogar tambem os grants padrao do service_role; somente SELECT e concedido abaixo.
revoke all on public.investigacoes_criacao_whatsapp from public, anon, authenticated, service_role;

create function public.proteger_correlacao_criacao_whatsapp()
returns trigger language plpgsql set search_path = '' as $$
begin
  if old.referencia_criacao is not null and
      row(new.referencia_criacao,new.nome_enviado,new.conta_criacao,new.ambiente_criacao)
      is distinct from row(old.referencia_criacao,old.nome_enviado,old.conta_criacao,old.ambiente_criacao) then
    raise exception 'Correlacao imutavel.';
  end if;
  if old.referencia_criacao is not null and old.chamada_externa_iniciada_em is not null and
    (new.chamada_externa_iniciada_em is distinct from old.chamada_externa_iniciada_em
      or new.status in ('falha','cancelada')) then
    raise exception 'Criacao correlacionada com efeito externo incerto.';
  end if;
  if old.referencia_criacao is not null and old.whatsapp_group_jid is not null
      and new.whatsapp_group_jid is distinct from old.whatsapp_group_jid then
    raise exception 'JID da criacao imutavel.';
  end if;
  if new.whatsapp_group_jid is not null and new.whatsapp_group_jid is distinct from old.whatsapp_group_jid then
    perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(new.whatsapp_group_jid, 17));
    if exists (select 1 from public.operacoes_criacao_grupo_whatsapp o
        where o.id <> new.id and o.whatsapp_group_jid = new.whatsapp_group_jid)
      or exists (select 1 from public.grupos_whatsapp g
        where g.whatsapp_group_id = new.whatsapp_group_jid
          and (g.turma_id is not null and g.turma_id <> new.turma_id or exists (
            select 1 from public.turmas_grupos_whatsapp t
            where t.grupo_whatsapp_id = g.id and t.turma_id <> new.turma_id))) then
      raise exception 'JID ja associado a outra operacao ou turma.';
    end if;
  end if;
  return new;
end $$;
-- Funcao exclusiva de trigger: nao conceder EXECUTE por heranca de PUBLIC.
revoke execute on function public.proteger_correlacao_criacao_whatsapp() from public, anon, authenticated;
create trigger proteger_correlacao_criacao_whatsapp before update
  on public.operacoes_criacao_grupo_whatsapp for each row execute function public.proteger_correlacao_criacao_whatsapp();

create function public.preparar_correlacao_criacao_whatsapp(
  p_operacao_id uuid, p_worker_id uuid, p_lease_token uuid, p_referencia text,
  p_nome text, p_conta text, p_ambiente text
) returns text language plpgsql security definer set search_path = '' as $$
declare op public.operacoes_criacao_grupo_whatsapp%rowtype;
begin
  select * into op from public.operacoes_criacao_grupo_whatsapp where id = p_operacao_id for update;
  if not found or op.worker_id is distinct from p_worker_id or op.lease_token is distinct from p_lease_token
    or op.lease_token is null or op.lease_expires_at <= clock_timestamp() or op.status <> 'processando'
    or op.chamada_externa_iniciada_em is not null then return 'bloqueado'; end if;
  if p_referencia is null or p_nome is null or p_conta is null or p_ambiente is null then return 'bloqueado'; end if;
  if op.referencia_criacao is not null then
    if row(op.referencia_criacao,op.nome_enviado,op.conta_criacao,op.ambiente_criacao)
      is not distinct from row(p_referencia,p_nome,p_conta,p_ambiente) then return 'preparado'; end if;
    return 'bloqueado';
  end if;
  begin
    update public.operacoes_criacao_grupo_whatsapp set referencia_criacao=p_referencia,
      nome_enviado=p_nome, conta_criacao=p_conta, ambiente_criacao=p_ambiente where id=p_operacao_id;
  exception when unique_violation then return 'colisao';
  end;
  return 'preparado';
end $$;

revoke all on function public.preparar_correlacao_criacao_whatsapp(uuid,uuid,uuid,text,text,text,text)
  from public, anon, authenticated;
grant execute on function public.preparar_correlacao_criacao_whatsapp(uuid,uuid,uuid,text,text,text,text) to service_role;


grant select on public.investigacoes_criacao_whatsapp to service_role;
create function public.recuperar_jid_criacao_whatsapp(
  p_operacao_id uuid, p_executor_id uuid, p_ambiente text, p_journal jsonb, p_triagem jsonb
) returns text language plpgsql security definer set search_path = '' as $$
declare
  op public.operacoes_criacao_grupo_whatsapp%rowtype;
  jid text := p_journal->>'jid';
  decisao text;
begin
  select * into strict op from public.operacoes_criacao_grupo_whatsapp where id=p_operacao_id;
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(op.turma_id::text, 0));
  select * into strict op from public.operacoes_criacao_grupo_whatsapp where id=p_operacao_id for update;
  if jsonb_typeof(p_triagem) is distinct from 'object' or octet_length(p_triagem::text)>32768
    or (p_journal is not null and (jsonb_typeof(p_journal)<>'object' or octet_length(p_journal::text)>2048))
    then raise exception 'Contrato de investigacao invalido.'; end if;

  if op.ambiente_criacao is not null and op.ambiente_criacao is distinct from p_ambiente then
    decisao := 'ambiente_divergente';
  elsif op.chamada_externa_iniciada_em is null then decisao := 'sem_marcador';
  elsif p_journal is null then
    decisao := case when op.whatsapp_group_jid is not null and op.status in ('indeterminada','concluida')
      then 'jid_preexistente' else 'sem_evidencia_determinante' end;
  elsif op.referencia_criacao is null or p_journal->'versao' is distinct from '1'::jsonb
    or p_journal->>'operacaoId' is distinct from op.id::text
    or p_journal->>'turmaId' is distinct from op.turma_id::text
    or p_journal->>'referencia' is distinct from op.referencia_criacao
    or p_journal->>'nome' is distinct from op.nome_enviado
    or p_journal->>'conta' is distinct from op.conta_criacao
    or p_journal->>'ambiente' is distinct from op.ambiente_criacao
    or p_journal->>'recebidoEm' is null
    or jid is null or jid !~ '^[0-9]+(-[0-9]+)?@g[.]us$' then decisao := 'journal_divergente';
  elsif op.whatsapp_group_jid is not null and op.whatsapp_group_jid <> jid then decisao := 'jid_divergente';
  elsif op.status not in ('indeterminada','processando','grupo_criado','concluida')
    or (op.status in ('processando','grupo_criado') and op.lease_expires_at > clock_timestamp()) then
    decisao := 'operacao_nao_recuperavel';
  elsif op.status = 'concluida' then decisao := 'jid_ja_persistido';
  else
    perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(jid, 17));
    if exists (select 1 from public.operacoes_criacao_grupo_whatsapp o
      where o.id <> op.id and o.whatsapp_group_jid = jid)
      or exists (select 1 from public.grupos_whatsapp g where g.whatsapp_group_id = jid
        and (g.turma_id is not null and g.turma_id <> op.turma_id or exists (
          select 1 from public.turmas_grupos_whatsapp t where t.grupo_whatsapp_id=g.id and t.turma_id<>op.turma_id)))
      or exists (select 1 from public.turmas_grupos_whatsapp t join public.grupos_whatsapp g on g.id=t.grupo_whatsapp_id
        where t.turma_id=op.turma_id and t.ativo and g.whatsapp_group_id is distinct from jid) then
      decisao := 'vinculo_incompativel';
    else
      update public.operacoes_criacao_grupo_whatsapp set status='indeterminada', whatsapp_group_jid=jid,
        worker_id=null, lease_token=null, lease_expires_at=null where id=op.id;
      decisao := case when op.whatsapp_group_jid is null then 'jid_recuperado' else 'jid_ja_persistido' end;
    end if;
  end if;
  insert into public.investigacoes_criacao_whatsapp(operacao_id,executor_id,ambiente,referencia,resultado,evidencias)
  values(op.id,p_executor_id,p_ambiente,op.referencia_criacao,decisao,
    jsonb_build_object('triagem',p_triagem,'origem',case when p_journal is not null then 'journal_validado_pelo_executor' end,
      'jid',case when decisao in ('jid_recuperado','jid_ja_persistido') then jid end));
  return decisao;
end $$;
revoke all on function public.recuperar_jid_criacao_whatsapp(uuid,uuid,text,jsonb,jsonb) from public, anon, authenticated;
grant execute on function public.recuperar_jid_criacao_whatsapp(uuid,uuid,text,jsonb,jsonb) to service_role;
grant select (operacao_criacao_id, aluno_id, jid_planejado, ordem) on public.participantes_criacao_grupo_whatsapp to service_role;

grant select (id,turma_id,nome_grupo,primeiro_aluno_id,primeiro_jid_planejado,
  chamada_externa_iniciada_em,whatsapp_group_jid,conta_criacao,referencia_criacao,nome_enviado,status)
  on public.operacoes_criacao_grupo_whatsapp to service_role;
