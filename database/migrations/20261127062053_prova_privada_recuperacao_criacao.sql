begin;

-- O namespace identifica esta implantação. Ele não é uma credencial.
create table integracao_privada.namespace_simulacao (
  unica boolean primary key default true check (unica),
  id uuid not null unique default gen_random_uuid()
);
insert into integracao_privada.namespace_simulacao default values;

-- Esta linha é o efeito persistido no simulador SQL, não um recibo fornecido
-- pelo executor. Não há chaves de assinatura nem payload livre nesta interface.
create table integracao_privada.efeitos_criacao_simulada (
  id uuid primary key default gen_random_uuid(),
  namespace_id uuid not null references integracao_privada.namespace_simulacao(id),
  versao integer not null default 1 check (versao = 1),
  ambiente text not null default 'INTEGRACAO' check (ambiente = 'INTEGRACAO'),
  tipo text not null default 'grupo_criado' check (tipo = 'grupo_criado'),
  execucao_id uuid not null references integracao_privada.execucoes(id),
  operacao_id uuid not null unique,
  turma_id uuid not null,
  origem_id uuid not null references integracao_privada.identidades(usuario_id),
  referencia text not null,
  nome_enviado text not null,
  conta text not null,
  jid text not null unique check (jid = 'mg-int-' || operacao_id::text || '@g.us'),
  retornado_em timestamptz not null default clock_timestamp(),
  foreign key (operacao_id,execucao_id)
    references public.operacoes_criacao_grupo_whatsapp(id,chave_escopo_integracao),
  foreign key (turma_id,execucao_id) references public.turmas(id,chave_escopo_integracao)
);
alter table integracao_privada.namespace_simulacao enable row level security;
alter table integracao_privada.efeitos_criacao_simulada enable row level security;
revoke all on integracao_privada.namespace_simulacao,integracao_privada.efeitos_criacao_simulada
  from public, anon, authenticated, service_role, magika_integracao, magika_integracao_api;

-- O componente confiável chama esta ação específica. Os valores do efeito
-- vêm exclusivamente do marcador e da correlação persistidos.
create function integracao_privada.criar_grupo_simulado(p_execucao_id uuid,p_operacao_id uuid)
returns table(evento_id uuid,namespace_id uuid,jid text)
language plpgsql set search_path = '' as $$
declare
  op public.operacoes_criacao_grupo_whatsapp%rowtype;
  titular uuid;
  turma uuid;
begin
  select o.* into op from public.operacoes_criacao_grupo_whatsapp o
    where o.id=p_operacao_id and o.execucao_integracao_id=p_execucao_id;
  if not found then raise exception using errcode='42501',message='Criação simulada indisponível.'; end if;
  titular := op.executor_integracao_lease_id;
  turma := op.turma_id;

  perform 1 from integracao_privada.identidades i
    where i.usuario_id=titular and i.papel='executor' and i.habilitada for share;
  if not found then raise exception using errcode='42501',message='Criação simulada indisponível.'; end if;
  perform 1 from integracao_privada.execucoes e
    where e.id=p_execucao_id and e.status='ativa' for share;
  if not found then raise exception using errcode='42501',message='Criação simulada indisponível.'; end if;
  perform 1 from integracao_privada.autorizacoes a
    where a.execucao_id=p_execucao_id and a.usuario_id=titular and a.revogada_em is null
      and a.valida_ate>clock_timestamp() for share;
  if not found then raise exception using errcode='42501',message='Criação simulada indisponível.'; end if;

  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(turma::text,0));
  select o.* into op from public.operacoes_criacao_grupo_whatsapp o
    where o.id=p_operacao_id and o.execucao_integracao_id=p_execucao_id
      and o.executor_integracao_lease_id=titular and o.turma_id=turma for update;
  if not found or op.ambiente_criacao is distinct from 'INTEGRACAO'
    or op.chamada_externa_iniciada_em is null or op.referencia_criacao is null
    or op.conta_criacao is null or op.nome_enviado is null then
    raise exception using errcode='42501',message='Criação simulada indisponível.';
  end if;

  return query select e.id,e.namespace_id,e.jid from integracao_privada.efeitos_criacao_simulada e
    where e.operacao_id=op.id and e.execucao_id=p_execucao_id and e.origem_id=titular;
  if found then return; end if;

  if op.status <> 'processando' or op.lease_expires_at is null
    or op.lease_expires_at <= clock_timestamp() or not exists (
      select 1 from integracao_privada.autorizacoes a
      where a.execucao_id=p_execucao_id and a.usuario_id=titular
        and a.revogada_em is null and a.valida_ate>clock_timestamp()
    ) then
    raise exception using errcode='42501',message='Criação simulada indisponível.';
  end if;

  return query
  insert into integracao_privada.efeitos_criacao_simulada as e
    (namespace_id,execucao_id,operacao_id,turma_id,origem_id,referencia,nome_enviado,conta,jid)
  select n.id,p_execucao_id,op.id,op.turma_id,titular,op.referencia_criacao,
    op.nome_enviado,op.conta_criacao,'mg-int-'||op.id::text||'@g.us'
  from integracao_privada.namespace_simulacao n
  returning e.id,e.namespace_id,e.jid;
end;
$$;
revoke all on function integracao_privada.criar_grupo_simulado(uuid,uuid)
  from public, anon, authenticated, service_role, magika_integracao, magika_integracao_api;

create function integracao_privada.exigir_efeito_para_jid()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if not exists (
    select 1 from integracao_privada.efeitos_criacao_simulada e
    where e.operacao_id=new.id and e.execucao_id=new.execucao_integracao_id
      and e.turma_id=new.turma_id and e.origem_id=new.executor_integracao_lease_id
      and e.conta=new.conta_criacao and e.referencia=new.referencia_criacao
      and e.nome_enviado=new.nome_enviado and e.ambiente=new.ambiente_criacao
      and e.jid=new.whatsapp_group_jid and e.retornado_em>=new.chamada_externa_iniciada_em
  ) then
    raise exception using errcode='42501',message='Efeito simulado indisponível.';
  end if;
  return new;
end;
$$;
revoke all on function integracao_privada.exigir_efeito_para_jid()
  from public, anon, authenticated, service_role, magika_integracao, magika_integracao_api;
create trigger exigir_efeito_para_jid before insert or update of whatsapp_group_jid
  on public.operacoes_criacao_grupo_whatsapp for each row
  when (new.execucao_integracao_id is not null and new.whatsapp_group_jid is not null)
  execute function integracao_privada.exigir_efeito_para_jid();

create function integracao_privada.recuperar_jid_criacao_integracao(
  p_execucao_id uuid,p_operacao_id uuid,p_namespace_id uuid,p_evento_id uuid,p_administrativo boolean
) returns text language plpgsql set search_path = '' as $$
declare
  ator uuid;
  op public.operacoes_criacao_grupo_whatsapp%rowtype;
  efeito integracao_privada.efeitos_criacao_simulada%rowtype;
begin
  if p_administrativo then
    ator := integracao_privada.identidade('administrador');
    perform 1 from integracao_privada.execucoes e where e.id=p_execucao_id
      and e.criada_por=ator and e.status in ('ativa','encerrando') for share;
    if not found then raise exception using errcode='42501',message='Execução indisponível.'; end if;
  else
    perform integracao_privada.verificar_executor(p_execucao_id);
    ator := auth.uid();
  end if;

  select * into op from public.operacoes_criacao_grupo_whatsapp
    where id=p_operacao_id and execucao_integracao_id=p_execucao_id
      and (p_administrativo or executor_integracao_lease_id=ator);
  if not found then return 'prova_indisponivel'; end if;
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(op.turma_id::text,0));
  select * into op from public.operacoes_criacao_grupo_whatsapp
    where id=p_operacao_id and execucao_integracao_id=p_execucao_id
      and (p_administrativo or executor_integracao_lease_id=ator) for update;
  if not found then return 'prova_indisponivel'; end if;
  if not p_administrativo then perform integracao_privada.verificar_executor(p_execucao_id); end if;

  select e.* into efeito from integracao_privada.efeitos_criacao_simulada e
    join integracao_privada.namespace_simulacao n on n.id=e.namespace_id
    where e.id=p_evento_id and e.namespace_id=p_namespace_id and e.execucao_id=p_execucao_id
      and e.operacao_id=op.id and e.turma_id=op.turma_id and e.origem_id=op.executor_integracao_lease_id
      and e.referencia=op.referencia_criacao and e.nome_enviado=op.nome_enviado and e.conta=op.conta_criacao
      and e.ambiente=op.ambiente_criacao and e.retornado_em>=op.chamada_externa_iniciada_em;
  if not found then return 'prova_indisponivel'; end if;
  if op.whatsapp_group_jid=efeito.jid and op.status in ('indeterminada','grupo_criado','concluida') then
    return 'jid_ja_persistido';
  end if;
  if op.whatsapp_group_jid is not null or op.status not in ('indeterminada','processando')
    or (op.status='processando' and op.lease_expires_at>clock_timestamp()) then
    return 'operacao_nao_recuperavel';
  end if;

  update public.operacoes_criacao_grupo_whatsapp
    set status='indeterminada',whatsapp_group_jid=efeito.jid,worker_id=null,
      lease_token=null,lease_expires_at=null,updated_at=clock_timestamp()
    where id=op.id and execucao_integracao_id=p_execucao_id;
  insert into public.investigacoes_criacao_whatsapp
    (operacao_id,executor_id,ambiente,referencia,resultado,evidencias,execucao_integracao_id)
  values (op.id,ator,'INTEGRACAO',op.referencia_criacao,'jid_recuperado',
    jsonb_build_object('evento_id',efeito.id,'namespace_id',efeito.namespace_id,'versao',efeito.versao,
      'jid',efeito.jid,'origem_id',efeito.origem_id,'retornado_em',efeito.retornado_em,
      'motivo','efeito_simulado_persistido','administrativo',p_administrativo),p_execucao_id);
  return 'jid_recuperado';
end;
$$;
revoke all on function integracao_privada.recuperar_jid_criacao_integracao(uuid,uuid,uuid,uuid,boolean)
  from public, anon, authenticated, service_role, magika_integracao, magika_integracao_api;

create function public.recuperar_jid_criacao_integracao(
  p_execucao_id uuid,p_operacao_id uuid,p_namespace_id uuid,p_evento_id uuid
) returns text language sql security definer set search_path = '' as $$
  select integracao_privada.recuperar_jid_criacao_integracao(
    p_execucao_id,p_operacao_id,p_namespace_id,p_evento_id,false
  );
$$;

create function public.recuperar_jid_criacao_integracao_admin(
  p_execucao_id uuid,p_operacao_id uuid,p_namespace_id uuid,p_evento_id uuid
) returns text language sql security definer set search_path = '' as $$
  select integracao_privada.recuperar_jid_criacao_integracao(
    p_execucao_id,p_operacao_id,p_namespace_id,p_evento_id,true
  );
$$;
revoke all on function public.recuperar_jid_criacao_integracao(uuid,uuid,uuid,uuid),
  public.recuperar_jid_criacao_integracao_admin(uuid,uuid,uuid,uuid)
  from public, anon, authenticated, service_role, magika_integracao;
grant execute on function public.recuperar_jid_criacao_integracao(uuid,uuid,uuid,uuid),
  public.recuperar_jid_criacao_integracao_admin(uuid,uuid,uuid,uuid) to magika_integracao;

commit;
