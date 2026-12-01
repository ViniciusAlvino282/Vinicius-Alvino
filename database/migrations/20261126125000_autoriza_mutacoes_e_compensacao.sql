begin;

-- A identidade da operação e a fila existentes são a unidade de exclusão.
alter table public.operacoes_grupo_whatsapp
  add column mutacao_protocolo boolean not null default false,
  add column mutacao_autorizada_em timestamptz,
  add column mutacao_inicio_em timestamptz,
  add column mutacao_retorno_em timestamptz,
  add column mutacao_revogada_em timestamptz,
  add column mutacao_reconciliada_em timestamptz,
  add column mutacao_pn text,
  add column mutacao_titular uuid,
  add column mutacao_credencial_hash text,
  add column mutacao_pagamento_conflitante uuid references public.pagamentos(id),
  add column compensacao_operacao_id uuid references public.operacoes_grupo_whatsapp(id),
  add column compensacao_remocao_id uuid references public.operacoes_grupo_whatsapp(id),
  add constraint mutacao_ordem_check check (
    (mutacao_inicio_em is null or (mutacao_autorizada_em is not null and mutacao_revogada_em is null))
    and (mutacao_retorno_em is null or mutacao_inicio_em is not null)
  );

create unique index uma_mutacao_whatsapp_por_aluno_grupo
on public.operacoes_grupo_whatsapp(aluno_id,grupo_id)
where mutacao_autorizada_em is not null and mutacao_revogada_em is null
  and mutacao_reconciliada_em is null and status in ('processando','indeterminada');

create unique index uma_compensacao_whatsapp_por_remocao
on public.operacoes_grupo_whatsapp(compensacao_remocao_id)
where compensacao_remocao_id is not null;

create function public.proteger_fases_mutacao_whatsapp()
returns trigger language plpgsql set search_path = '' as $$
begin
  if old.status in ('pendente','falha') and new.status='processando' then
    new.mutacao_protocolo:=true;
    new.mutacao_autorizada_em:=null;
    new.mutacao_inicio_em:=null;
    new.mutacao_retorno_em:=null;
    new.mutacao_revogada_em:=null;
    new.mutacao_reconciliada_em:=null;
    new.mutacao_titular:=null;
    new.mutacao_pn:=null;
    new.mutacao_credencial_hash:=null;
    new.mutacao_pagamento_conflitante:=null;
  elsif old.mutacao_protocolo and old.status='processando' and new.status='indeterminada'
    and old.mutacao_inicio_em is null and old.lease_expires_at<=clock_timestamp() then
    new.status:='falha';
    new.agendada_para:=pg_catalog.now();
    new.ultimo_erro:='Lease expirado antes do marcador; nova reivindicacao exige revalidacao.';
    if old.mutacao_autorizada_em is not null then new.mutacao_revogada_em:=clock_timestamp(); end if;
  elsif old.mutacao_inicio_em is not null and new.mutacao_reconciliada_em is null then
    if new.status in ('falha','pendente','cancelada') then
      raise exception 'Mutacao iniciada exige confirmacao ou reconciliacao.';
    end if;
    if new.status='concluida' and new.mutacao_retorno_em is null then
      raise exception 'Retorno externo ainda nao comprovado.';
    end if;
  end if;
  return new;
end $$;
create trigger proteger_fases_mutacao_whatsapp before update on public.operacoes_grupo_whatsapp
for each row execute function public.proteger_fases_mutacao_whatsapp();

create function public.registrar_conflito_pagamento_whatsapp()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.acao <> 'adicionar' or new.status <> 'pendente' or new.pagamento_id is null
    or not exists(select 1 from public.pagamentos p where p.id=new.pagamento_id and p.status='aprovado') then
    return new;
  end if;
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(new.aluno_id::text||':'||new.grupo_id::text,0));

  update public.operacoes_grupo_whatsapp o set
    status='cancelada',worker_id=null,lease_token=null,lease_expires_at=null,
    mutacao_revogada_em=clock_timestamp(),mutacao_pagamento_conflitante=new.pagamento_id,
    ultimo_erro='Autorizacao de remocao revogada por pagamento antes do inicio.',
    resultado=coalesce(o.resultado,'{}') || jsonb_build_object('revogacao_mutacao',
      jsonb_build_object('pagamento_id',new.pagamento_id,'em',clock_timestamp())),
    updated_at=clock_timestamp()
  where o.aluno_id=new.aluno_id and o.grupo_id=new.grupo_id and o.acao='remover'
    and o.status='processando' and o.mutacao_autorizada_em is not null
    and o.mutacao_inicio_em is null and o.mutacao_revogada_em is null;

  update public.operacoes_grupo_whatsapp o set
    mutacao_pagamento_conflitante=coalesce(o.mutacao_pagamento_conflitante,new.pagamento_id),
    resultado=coalesce(o.resultado,'{}') || jsonb_build_object('conflitos_mutacao',
      coalesce(o.resultado->'conflitos_mutacao','[]') ||
      jsonb_build_array(jsonb_build_object('pagamento_id',new.pagamento_id,'em',clock_timestamp()))),
    updated_at=clock_timestamp()
  where o.aluno_id=new.aluno_id and o.grupo_id=new.grupo_id and o.acao='remover'
    and o.status in ('processando','indeterminada') and o.mutacao_inicio_em is not null
    and o.mutacao_reconciliada_em is null;
  return new;
end $$;
create trigger registrar_conflito_pagamento_whatsapp after insert on public.operacoes_grupo_whatsapp
for each row execute function public.registrar_conflito_pagamento_whatsapp();

create function public.inclusao_elegivel_para_mutacao(p_op public.operacoes_grupo_whatsapp)
returns boolean language sql set search_path = '' as $$
  select case p_op.tipo_concessao
    when 'primeira_concessao' then exists(select 1 from public.primeira_concessao_operacional(p_op))
    when 'renovacao' then not (public.calcular_renovacao_whatsapp(p_op) ? 'motivo')
    when 'reinsercao' then exists(select 1 from public.periodos_acesso p
      where p.id=p_op.periodo_origem_id and p.aluno_id=p_op.aluno_id and p.grupo_id=p_op.grupo_id
        and p.status in ('ativo','agendado') and p.termina_em>clock_timestamp())
    else false end
$$;

create function public.mutacao_whatsapp_elegivel(p_op public.operacoes_grupo_whatsapp,p_jid text)
returns boolean language sql set search_path = '' as $$
  select p_jid is not null and exists(select 1 from public.alunos a
      where a.id=p_op.aluno_id and public.pn_cadastrado_elegivel(a.telefone)=p_jid)
    and exists(select 1 from public.grupos_whatsapp g where g.id=p_op.grupo_id
      and g.ativo and g.autorizado and g.disponivel_no_whatsapp and g.modo_operacao='operacao_controlada'
      and g.whatsapp_group_id ~ '^[0-9]+(-[0-9]+)?@g[.]us$')
    and not exists(select 1 from public.operacoes_grupo_whatsapp outra
      where outra.id<>p_op.id and outra.aluno_id=p_op.aluno_id and outra.grupo_id=p_op.grupo_id
        and (outra.status='indeterminada' or (outra.status='processando' and outra.mutacao_autorizada_em is not null
          and outra.mutacao_revogada_em is null and outra.mutacao_reconciliada_em is null)))
    and (p_op.compensacao_remocao_id is null or exists (
      select 1 from public.operacoes_grupo_whatsapp origem
      where origem.id=p_op.compensacao_remocao_id and origem.aluno_id=p_op.aluno_id and origem.grupo_id=p_op.grupo_id
        and origem.acao='remover' and origem.status='concluida' and origem.mutacao_reconciliada_em is not null
        and origem.resultado->'reconciliacao_mutacao'->>'presenca'='ausente'
        and origem.compensacao_operacao_id=p_op.id
    ))
    and case p_op.acao
      when 'adicionar' then public.inclusao_elegivel_para_mutacao(p_op)
      when 'remover' then
        exists(select 1 from public.participacoes_grupo p where p.aluno_id=p_op.aluno_id and p.grupo_id=p_op.grupo_id
          and p.status='remocao_pendente')
        and not exists(select 1 from public.periodos_acesso p where p.aluno_id=p_op.aluno_id and p.grupo_id=p_op.grupo_id
          and p.status in ('ativo','agendado') and p.termina_em>clock_timestamp())
        and not exists(select 1 from public.operacoes_grupo_whatsapp o where o.aluno_id=p_op.aluno_id and o.grupo_id=p_op.grupo_id
          and o.acao='adicionar' and o.status in ('pendente','processando','falha','indeterminada'))
      else false end
$$;

-- O lease existente autentica as fases; o hash permite registrar um retorno
-- tardio do titular original mesmo depois de o sweep limpar o lease.
create function public.transicionar_mutacao_whatsapp(p_operacao_id uuid,p_worker_id uuid,p_lease_token uuid,
  p_fase text,p_jid text default null)
returns boolean language plpgsql security definer set search_path = '' as $$
declare
  op public.operacoes_grupo_whatsapp%rowtype;
  credencial text;
  instante timestamptz;
begin
  if p_worker_id is null or p_lease_token is null or p_fase is null then return false; end if;
  select * into op from public.operacoes_grupo_whatsapp where id=p_operacao_id;
  if not found then return false; end if;
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(op.aluno_id::text||':'||op.grupo_id::text,0));
  select * into strict op from public.operacoes_grupo_whatsapp where id=p_operacao_id for update;
  instante:=clock_timestamp();
  credencial:=encode(sha256(convert_to(p_lease_token::text,'UTF8')),'hex');

  if p_fase='retorno' then
    if op.status not in ('processando','indeterminada') or op.mutacao_inicio_em is null
       or op.mutacao_reconciliada_em is not null or op.mutacao_titular is distinct from p_worker_id
       or op.mutacao_credencial_hash is distinct from credencial then return false; end if;
    update public.operacoes_grupo_whatsapp set mutacao_retorno_em=coalesce(mutacao_retorno_em,instante),
      updated_at=instante where id=op.id;
    return true;
  end if;

  if op.status<>'processando' or op.worker_id is distinct from p_worker_id
     or op.lease_token is distinct from p_lease_token or op.lease_expires_at is null
     or op.lease_expires_at<=instante or op.mutacao_revogada_em is not null
     or op.mutacao_inicio_em is not null or op.mutacao_pagamento_conflitante is not null
     or not coalesce(public.mutacao_whatsapp_elegivel(op,p_jid),false) then return false; end if;

  if p_fase='autorizar' and op.mutacao_autorizada_em is null then
    update public.operacoes_grupo_whatsapp set mutacao_protocolo=true,mutacao_autorizada_em=instante,
      mutacao_titular=p_worker_id,mutacao_credencial_hash=credencial,mutacao_pn=p_jid,
      resultado=coalesce(resultado,'{}') || jsonb_build_object('autorizacao_mutacao_em',instante),
      updated_at=instante where id=op.id;
    return true;
  elsif p_fase='iniciar' and op.mutacao_autorizada_em is not null and op.mutacao_pn=p_jid
    and op.mutacao_titular=p_worker_id and op.mutacao_credencial_hash=credencial then
    update public.operacoes_grupo_whatsapp set mutacao_inicio_em=instante,
      resultado=coalesce(resultado,'{}') || jsonb_build_object('inicio_mutacao_em',instante),
      updated_at=instante where id=op.id;
    return true;
  end if;
  return false;
end $$;
revoke all on function public.proteger_fases_mutacao_whatsapp(),public.registrar_conflito_pagamento_whatsapp(),
  public.inclusao_elegivel_para_mutacao(public.operacoes_grupo_whatsapp),
  public.mutacao_whatsapp_elegivel(public.operacoes_grupo_whatsapp,text)
  from public,anon,authenticated,service_role;
revoke all on function public.transicionar_mutacao_whatsapp(uuid,uuid,uuid,text,text) from public,anon,authenticated;
grant execute on function public.transicionar_mutacao_whatsapp(uuid,uuid,uuid,text,text) to service_role;


-- O formato é o do diagnóstico de presença. O hash vincula a consulta ao
-- PN reservado, sem colocar o número ou credencial na evidência da RPC.
create function public.evidencia_mutacao_whatsapp_valida(p_op public.operacoes_grupo_whatsapp,
  p_presente boolean,p_dados jsonb)
returns boolean language plpgsql set search_path = '' as $$
declare
  jid text;
  consultado timestamptz;
begin
  if p_presente is null or p_op.mutacao_retorno_em is null
    or p_dados->'consulta_conclusiva' is distinct from 'true'::jsonb
    or p_dados->'membro_encontrado' is distinct from to_jsonb(p_presente)
    or p_dados->>'presenca' is distinct from (case when p_presente then 'presente' else 'ausente' end)
    or p_dados->>'motivo' is distinct from (case when p_presente then 'identificador_confirmado_no_modo_do_grupo'
          else 'sem_correspondencia_na_lista_comparavel' end)
    or p_dados->>'aluno_id' is distinct from p_op.aluno_id::text
    or p_dados->>'operacao_id' is distinct from p_op.id::text
    or p_dados->>'pn_sha256' is distinct from encode(sha256(convert_to(p_op.mutacao_pn,'UTF8')),'hex')
    or not coalesce(pg_input_is_valid(p_dados->>'consultado_em','timestamp with time zone'),false) then return false; end if;
  select whatsapp_group_id into jid from public.grupos_whatsapp where id=p_op.grupo_id;
  consultado:=(p_dados->>'consultado_em')::timestamptz;
  return coalesce(jid=p_dados->>'grupo_jid' and consultado>=p_op.mutacao_retorno_em
    and consultado<=clock_timestamp(),false);
end $$;
revoke all on function public.evidencia_mutacao_whatsapp_valida(public.operacoes_grupo_whatsapp,boolean,jsonb)
  from public,anon,authenticated,service_role;

alter function public.reconciliar_remocao_grupo_whatsapp(uuid,boolean,jsonb,text)
  rename to reconciliar_remocao_grupo_whatsapp_legado;
revoke all on function public.reconciliar_remocao_grupo_whatsapp_legado(uuid,boolean,jsonb,text)
  from public,anon,authenticated,service_role;

create function public.reconciliar_remocao_grupo_whatsapp(
  p_operacao_id uuid,p_membro_encontrado boolean,p_resultado_consulta jsonb default '{}'::jsonb,
  p_observacao text default null
)
returns text language plpgsql security definer set search_path = '' as $$
declare
  op public.operacoes_grupo_whatsapp%rowtype;
  compensacao uuid;
  periodo uuid;
  pendencia text;
begin
  select * into strict op from public.operacoes_grupo_whatsapp where id=p_operacao_id and acao='remover';
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(op.aluno_id::text||':'||op.grupo_id::text,0));
  select * into strict op from public.operacoes_grupo_whatsapp where id=p_operacao_id for update;
  if op.mutacao_inicio_em is null then
    return public.reconciliar_remocao_grupo_whatsapp_legado(p_operacao_id,p_membro_encontrado,p_resultado_consulta,p_observacao);
  end if;
  if op.mutacao_reconciliada_em is not null or op.status='concluida' then return op.status; end if;
  if op.status<>'indeterminada' then raise exception 'Remocao iniciada ainda nao esta em reconciliacao.'; end if;
  if not public.evidencia_mutacao_whatsapp_valida(op,p_membro_encontrado,p_resultado_consulta) then
    update public.operacoes_grupo_whatsapp set resultado=coalesce(resultado,'{}') || jsonb_build_object(
      'bloqueio_reconciliacao',jsonb_build_object('em',clock_timestamp(),'motivo',
        case when op.mutacao_retorno_em is null then 'termino_externo_nao_comprovado'
          else 'consulta_inconclusiva_ou_incompativel' end))
    where id=op.id;
    return 'indeterminada';
  end if;

  update public.operacoes_grupo_whatsapp set
    status=case when p_membro_encontrado then 'cancelada' else 'concluida' end,
    mutacao_reconciliada_em=clock_timestamp(),
    concluido_em=case when not p_membro_encontrado then clock_timestamp() else null end,
    worker_id=null,lease_token=null,lease_expires_at=null,ultimo_erro=null,updated_at=clock_timestamp(),
    resultado=coalesce(resultado,'{}') || jsonb_build_object('reconciliacao_mutacao',p_resultado_consulta)
  where id=op.id;

  update public.participacoes_grupo set
    status=case when p_membro_encontrado then 'membro' else 'removido' end,
    saiu_em=case when p_membro_encontrado then null else coalesce(saiu_em,clock_timestamp()) end
  where aluno_id=op.aluno_id and grupo_id=op.grupo_id;

  if p_membro_encontrado then return 'cancelada'; end if;

  if not exists(select 1 from public.alunos a where a.id=op.aluno_id
      and public.pn_cadastrado_elegivel(a.telefone)=op.mutacao_pn) then
    pendencia:='identidade_atual_divergente';
  elsif not exists(select 1 from public.grupos_whatsapp g where g.id=op.grupo_id
      and g.ativo and g.autorizado and g.disponivel_no_whatsapp and g.modo_operacao='operacao_controlada') then
    pendencia:='grupo_indisponivel';
  elsif exists(select 1 from public.operacoes_grupo_whatsapp o where o.aluno_id=op.aluno_id and o.grupo_id=op.grupo_id
      and o.id<>op.id and o.status in ('processando','indeterminada')) then
    pendencia:='operacao_incompativel';
  else
    select o.id into compensacao from public.operacoes_grupo_whatsapp o
    where o.aluno_id=op.aluno_id and o.grupo_id=op.grupo_id and o.acao='adicionar'
      and o.status in ('pendente','falha') and o.agendada_para<=clock_timestamp()
      and o.compensacao_remocao_id is null and public.inclusao_elegivel_para_mutacao(o)
    order by case when o.pagamento_id is not null then 0 else 1 end,o.created_at,o.id limit 1 for update;

    if compensacao is null then
      select p.id into periodo from public.periodos_acesso p
      where p.aluno_id=op.aluno_id and p.grupo_id=op.grupo_id and p.status in ('ativo','agendado')
        and p.inicio_em<=clock_timestamp() and p.termina_em>clock_timestamp()
      order by p.termina_em desc,p.id limit 1;
      if periodo is not null and exists(select 1 from public.participacoes_grupo p where p.aluno_id=op.aluno_id
           and p.grupo_id=op.grupo_id and p.status='removido') then
        select r.operacao_id into strict compensacao from public.solicitar_reinsercao_grupo_whatsapp(
          op.aluno_id,op.grupo_id,periodo,op.id) r;
      else
        pendencia:='sem_acesso_ou_concessao_elegivel';
      end if;
    end if;
  end if;

  if compensacao is not null then
    update public.operacoes_grupo_whatsapp set compensacao_remocao_id=op.id where id=compensacao;
  end if;
  update public.operacoes_grupo_whatsapp set compensacao_operacao_id=compensacao,
    resultado=coalesce(resultado,'{}') || jsonb_build_object('compensacao',jsonb_build_object(
      'operacao_id',compensacao,'motivo',pendencia,'em',clock_timestamp()))
  where id=op.id;
  return 'concluida';
end $$;

alter function public.reconciliar_inclusao_grupo_whatsapp(uuid,boolean,jsonb,text)
  rename to reconciliar_inclusao_grupo_whatsapp_legado;
revoke all on function public.reconciliar_inclusao_grupo_whatsapp_legado(uuid,boolean,jsonb,text)
  from public,anon,authenticated,service_role;

create function public.reconciliar_inclusao_grupo_whatsapp(
  p_operacao_id uuid,p_membro_encontrado boolean,p_resultado_consulta jsonb default '{}'::jsonb,
  p_observacao text default null
)
returns text language plpgsql security definer set search_path = '' as $$
declare
  op public.operacoes_grupo_whatsapp%rowtype;
begin
  select * into strict op from public.operacoes_grupo_whatsapp where id=p_operacao_id and acao='adicionar';
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(op.aluno_id::text||':'||op.grupo_id::text,0));
  select * into strict op from public.operacoes_grupo_whatsapp where id=p_operacao_id for update;
  if op.mutacao_inicio_em is not null then
    if op.mutacao_reconciliada_em is not null then return op.status; end if;
    if op.status<>'indeterminada' then raise exception 'Inclusao iniciada ainda nao esta em reconciliacao.'; end if;
    if not public.evidencia_mutacao_whatsapp_valida(op,p_membro_encontrado,p_resultado_consulta) then
      update public.operacoes_grupo_whatsapp set resultado=coalesce(resultado,'{}') || jsonb_build_object(
        'bloqueio_reconciliacao',jsonb_build_object('em',clock_timestamp(),'motivo',
          case when op.mutacao_retorno_em is null then 'termino_externo_nao_comprovado'
            else 'consulta_inconclusiva_ou_incompativel' end))
      where id=op.id;
      return 'indeterminada';
    end if;
    update public.operacoes_grupo_whatsapp set mutacao_reconciliada_em=clock_timestamp() where id=op.id;
  end if;
  return public.reconciliar_inclusao_grupo_whatsapp_legado(p_operacao_id,p_membro_encontrado,p_resultado_consulta,p_observacao);
end $$;

-- A consulta não reivindica. A RPC específica de inclusão faz a aquisição sob
-- lock; concorrentes podem ver o mesmo id, mas não adquirem o mesmo lease.
create function public.proxima_compensacao_whatsapp()
returns uuid language sql security definer set search_path = '' as $$
  select o.id from public.operacoes_grupo_whatsapp o
  where o.compensacao_remocao_id is not null and o.acao='adicionar' and (
    (o.status='processando' and o.lease_expires_at<=clock_timestamp()) or
    (o.status in ('pendente','falha') and o.agendada_para<=clock_timestamp()
      and public.inclusao_elegivel_para_mutacao(o)
      and exists(select 1 from public.grupos_whatsapp g where g.id=o.grupo_id and g.ativo
        and g.autorizado and g.disponivel_no_whatsapp and g.modo_operacao='operacao_controlada')
      and exists(select 1 from public.alunos a where a.id=o.aluno_id and public.pn_cadastrado_elegivel(a.telefone) is not null)
      and not exists(select 1 from public.operacoes_grupo_whatsapp outra where outra.id<>o.id
        and outra.aluno_id=o.aluno_id and outra.grupo_id=o.grupo_id and outra.status='indeterminada'))
  ) order by o.agendada_para,o.created_at,o.id limit 1
$$;
revoke all on function public.reconciliar_remocao_grupo_whatsapp(uuid,boolean,jsonb,text),
  public.reconciliar_inclusao_grupo_whatsapp(uuid,boolean,jsonb,text),public.proxima_compensacao_whatsapp()
  from public,anon,authenticated;
grant execute on function public.reconciliar_remocao_grupo_whatsapp(uuid,boolean,jsonb,text),
  public.reconciliar_inclusao_grupo_whatsapp(uuid,boolean,jsonb,text),public.proxima_compensacao_whatsapp()
  to service_role;


-- Compatibilidade de expiracao: o marcador atual ou legado impede retomada.
-- Estado misto (protocolo novo sem marcador novo, mas com marcador legado)
-- fica bloqueado para investigacao; o trigger original nao e alterado.
CREATE OR REPLACE FUNCTION public.reivindicar_operacoes_grupo_whatsapp(p_worker_id uuid, p_limite integer DEFAULT 5, p_lease_segundos integer DEFAULT 120)
 RETURNS TABLE(operacao_id uuid, lease_token uuid, lease_expires_at timestamp with time zone, pagamento_id uuid, matricula_id uuid, aluno_id uuid, aluno_telefone text, grupo_id uuid, grupo_jid text, comprado_em timestamp with time zone, duracao_dias integer, turma_inicio_em timestamp with time zone, fuso_horario text)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if p_worker_id is null then raise exception 'worker_id é obrigatório.'; end if;
  if p_limite is null or p_limite < 1 or p_limite > 50 then
    raise exception 'Limite deve estar entre 1 e 50.';
  end if;
  if p_lease_segundos is null or p_lease_segundos < 30 or p_lease_segundos > 900 then
    raise exception 'Lease deve estar entre 30 e 900 segundos.';
  end if;

  update public.operacoes_grupo_whatsapp as op
  set status = 'pendente',
      ultimo_erro = 'Lease expirado antes da chamada externa; retomada segura.',
      worker_id = null, lease_token = null, lease_expires_at = null,
      updated_at = pg_catalog.now()
  where op.acao = 'adicionar'
    and op.status = 'processando'
    and op.lease_expires_at <= pg_catalog.now()
    and op.chamada_externa_iniciada_em is null
    and op.mutacao_inicio_em is null;

  update public.operacoes_grupo_whatsapp as op
  set status = 'indeterminada',
      ultimo_erro = 'Lease expirado; resultado externo precisa ser reconciliado antes de nova tentativa.',
      worker_id = null,
      lease_token = null,
      lease_expires_at = null,
      updated_at = pg_catalog.now()
  where op.acao = 'adicionar'
    and op.status = 'processando'
    and op.lease_expires_at <= pg_catalog.now()
    and (op.chamada_externa_iniciada_em is not null or op.mutacao_inicio_em is not null)
    and not (op.mutacao_protocolo and op.mutacao_inicio_em is null);

  return query
  with candidatos as (
    select o.id
    from public.operacoes_grupo_whatsapp o
    join public.pagamentos pg
      on pg.id = o.pagamento_id
     and pg.status = 'aprovado'
     and pg.duracao_dias_contratada > 0
    join public.matriculas m
      on m.id = o.matricula_id
     and m.aluno_id = o.aluno_id
     and m.status = 'ativa'
    join public.alunos al
      on al.id = o.aluno_id
     and nullif(btrim(al.telefone), '') is not null
    join public.grupos_whatsapp g
      on g.id = o.grupo_id
     and g.ativo = true
     and g.autorizado = true
     and g.disponivel_no_whatsapp = true
     and g.modo_operacao = 'operacao_controlada'
     and right(g.whatsapp_group_id, 5) = '@g.us'
    where o.acao = 'adicionar'
      and o.status in ('pendente','falha')
      and o.agendada_para <= pg_catalog.now()
    order by o.agendada_para, o.created_at
    for update of o skip locked
    limit p_limite
  ),
  atualizadas as (
    update public.operacoes_grupo_whatsapp o
    set status = 'processando',
        tentativas = o.tentativas + 1,
        worker_id = p_worker_id,
        lease_token = pg_catalog.gen_random_uuid(),
        lease_expires_at = pg_catalog.now()
          + pg_catalog.make_interval(secs => p_lease_segundos),
        iniciado_em = pg_catalog.now(),
        updated_at = pg_catalog.now(),
        ultimo_erro = null
    from candidatos c
    where o.id = c.id
    returning o.*
  )
  select
    a.id,
    a.lease_token,
    a.lease_expires_at,
    a.pagamento_id,
    a.matricula_id,
    a.aluno_id,
    al.telefone,
    a.grupo_id,
    g.whatsapp_group_id,
    pg.comprado_em,
    pg.duracao_dias_contratada,
    t.inicio_em,
    t.fuso_horario
  from atualizadas a
  join public.alunos al on al.id = a.aluno_id
  join public.grupos_whatsapp g on g.id = a.grupo_id
  join public.pagamentos pg on pg.id = a.pagamento_id
  join public.matriculas m on m.id = a.matricula_id
  join public.turmas t on t.id = m.turma_id;
end;
$function$;

CREATE OR REPLACE FUNCTION public.reivindicar_remocao_especifica_grupo_whatsapp(p_worker_id uuid, p_operacao_id uuid, p_lease_segundos integer DEFAULT 180)
 RETURNS TABLE(operacao_id uuid, lease_token uuid, lease_expires_at timestamp with time zone, participacao_id uuid, aluno_id uuid, aluno_telefone text, grupo_id uuid, grupo_jid text)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_aluno_id uuid;
  v_grupo_id uuid;
begin
  if p_worker_id is null or p_operacao_id is null then
    raise exception 'Worker e operação são obrigatórios.';
  end if;
  if p_lease_segundos is null or p_lease_segundos < 30 or p_lease_segundos > 900 then
    raise exception 'Lease deve estar entre 30 e 900 segundos.';
  end if;

  -- Obtém a chave lógica sem bloquear a linha; depois serializa aluno/grupo.
  select o.aluno_id, o.grupo_id
  into v_aluno_id, v_grupo_id
  from public.operacoes_grupo_whatsapp o
  where o.id = p_operacao_id and o.acao = 'remover';

  if not found then
    raise exception 'Operação de remoção não encontrada.';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(v_aluno_id::text || ':' || v_grupo_id::text, 0)
  );

  update public.operacoes_grupo_whatsapp o
  set status = 'pendente',
      ultimo_erro = 'Lease expirado antes da chamada externa; retomada segura.',
      worker_id = null, lease_token = null, lease_expires_at = null,
      updated_at = pg_catalog.now()
  where o.id = p_operacao_id
    and o.acao = 'remover'
    and o.status = 'processando'
    and (o.lease_expires_at is null or o.lease_expires_at <= pg_catalog.now())
    and o.chamada_externa_iniciada_em is null
    and o.mutacao_inicio_em is null;

  update public.operacoes_grupo_whatsapp o
  set status = 'indeterminada',
      ultimo_erro = 'Lease expirado; resultado externo precisa ser reconciliado.',
      worker_id = null,
      lease_token = null,
      lease_expires_at = null,
      updated_at = pg_catalog.now()
  where o.id = p_operacao_id
    and o.acao = 'remover'
    and o.status = 'processando'
    and (o.lease_expires_at is null or o.lease_expires_at <= pg_catalog.now())
    and (o.chamada_externa_iniciada_em is not null or o.mutacao_inicio_em is not null)
    and not (o.mutacao_protocolo and o.mutacao_inicio_em is null);

  return query
  with candidato as (
    select o.id
    from public.operacoes_grupo_whatsapp o
    join lateral (
      select part.id, part.status
      from public.participacoes_grupo part
      where part.aluno_id = o.aluno_id
        and part.grupo_id = o.grupo_id
      order by part.created_at desc, part.id desc
      limit 1
    ) part on part.status = 'remocao_pendente'
    join public.alunos a
      on a.id = o.aluno_id
     and nullif(pg_catalog.btrim(a.telefone), '') is not null
    join public.grupos_whatsapp g
      on g.id = o.grupo_id
     and g.ativo = true
     and g.autorizado = true
     and g.disponivel_no_whatsapp = true
     and g.modo_operacao = 'operacao_controlada'
     and right(g.whatsapp_group_id, 5) = '@g.us'
    where o.id = p_operacao_id
      and o.acao = 'remover'
      and o.status in ('pendente','falha')
      and o.agendada_para <= pg_catalog.now()
      and not exists (
        select 1 from public.periodos_acesso pa
        where pa.aluno_id = o.aluno_id
          and pa.grupo_id = o.grupo_id
          and pa.status in ('ativo','agendado')
          and pa.termina_em > pg_catalog.now()
      )
      and not exists (
        select 1 from public.operacoes_grupo_whatsapp addop
        where addop.aluno_id = o.aluno_id
          and addop.grupo_id = o.grupo_id
          and addop.acao = 'adicionar'
          and addop.status in ('pendente','processando','falha','indeterminada')
      )
    for update of o skip locked
  ),
  atualizada as (
    update public.operacoes_grupo_whatsapp o
    set status = 'processando',
        tentativas = o.tentativas + 1,
        worker_id = p_worker_id,
        lease_token = pg_catalog.gen_random_uuid(),
        lease_expires_at = pg_catalog.now() + pg_catalog.make_interval(secs => p_lease_segundos),
        iniciado_em = pg_catalog.now(),
        updated_at = pg_catalog.now(),
        ultimo_erro = null
    from candidato c
    where o.id = c.id
    returning o.*
  )
  select u.id, u.lease_token, u.lease_expires_at,
    part.id, a.id, a.telefone, g.id, g.whatsapp_group_id
  from atualizada u
  join lateral (
    select part.id
    from public.participacoes_grupo part
    where part.aluno_id = u.aluno_id
      and part.grupo_id = u.grupo_id
    order by part.created_at desc, part.id desc
    limit 1
  ) part on true
  join public.alunos a on a.id = u.aluno_id
  join public.grupos_whatsapp g on g.id = u.grupo_id;
end;
$function$;

CREATE OR REPLACE FUNCTION public.reivindicar_remocoes_grupo_whatsapp(p_worker_id uuid, p_limite integer DEFAULT 5, p_lease_segundos integer DEFAULT 120)
 RETURNS TABLE(operacao_id uuid, lease_token uuid, lease_expires_at timestamp with time zone, participacao_id uuid, aluno_id uuid, aluno_telefone text, grupo_id uuid, grupo_jid text)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if p_worker_id is null then
    raise exception 'worker_id é obrigatório.';
  end if;
  if p_limite is null or p_limite < 1 or p_limite > 50 then
    raise exception 'Limite deve estar entre 1 e 50.';
  end if;
  if p_lease_segundos is null or p_lease_segundos < 30 or p_lease_segundos > 900 then
    raise exception 'Lease deve estar entre 30 e 900 segundos.';
  end if;

  update public.operacoes_grupo_whatsapp o
  set status = 'pendente',
      ultimo_erro = 'Lease expirado antes da chamada externa; retomada segura.',
      worker_id = null, lease_token = null, lease_expires_at = null,
      updated_at = pg_catalog.now()
  where o.acao = 'remover'
    and o.status = 'processando'
    and o.lease_expires_at <= pg_catalog.now()
    and o.chamada_externa_iniciada_em is null
    and o.mutacao_inicio_em is null;

  update public.operacoes_grupo_whatsapp o
  set status = 'indeterminada',
      ultimo_erro = 'Lease de remoção expirado; consulte os participantes antes de reconciliar.',
      worker_id = null,
      lease_token = null,
      lease_expires_at = null,
      updated_at = pg_catalog.now()
  where o.acao = 'remover'
    and o.status = 'processando'
    and o.lease_expires_at <= pg_catalog.now()
    and (o.chamada_externa_iniciada_em is not null or o.mutacao_inicio_em is not null)
    and not (o.mutacao_protocolo and o.mutacao_inicio_em is null);

  return query
  with candidatos as (
    select o.id
    from public.operacoes_grupo_whatsapp o
    join public.participacoes_grupo pg
      on pg.aluno_id = o.aluno_id
     and pg.grupo_id = o.grupo_id
     and pg.status = 'remocao_pendente'
    join public.alunos a
      on a.id = o.aluno_id
     and nullif(btrim(a.telefone), '') is not null
    join public.grupos_whatsapp g
      on g.id = o.grupo_id
     and g.ativo = true
     and g.autorizado = true
     and g.disponivel_no_whatsapp = true
     and g.modo_operacao = 'operacao_controlada'
     and right(g.whatsapp_group_id, 5) = '@g.us'
    where o.acao = 'remover'
      and o.status in ('pendente','falha')
      and o.agendada_para <= pg_catalog.now()
      and not exists (
        select 1
        from public.periodos_acesso pa
        where pa.aluno_id = o.aluno_id
          and pa.grupo_id = o.grupo_id
          and pa.status in ('ativo','agendado')
          and pa.termina_em > pg_catalog.now()
      )
    order by o.agendada_para, o.created_at
    for update of o skip locked
    limit p_limite
  ),
  atualizadas as (
    update public.operacoes_grupo_whatsapp o
    set status = 'processando',
        tentativas = o.tentativas + 1,
        worker_id = p_worker_id,
        lease_token = pg_catalog.gen_random_uuid(),
        lease_expires_at = pg_catalog.now()
          + pg_catalog.make_interval(secs => p_lease_segundos),
        iniciado_em = pg_catalog.now(),
        updated_at = pg_catalog.now(),
        ultimo_erro = null
    from candidatos c
    where o.id = c.id
    returning o.*
  )
  select
    a.id,
    a.lease_token,
    a.lease_expires_at,
    pg.id,
    al.id,
    al.telefone,
    g.id,
    g.whatsapp_group_id
  from atualizadas a
  join public.participacoes_grupo pg
    on pg.aluno_id = a.aluno_id
   and pg.grupo_id = a.grupo_id
  join public.alunos al on al.id = a.aluno_id
  join public.grupos_whatsapp g on g.id = a.grupo_id;
end;
$function$;

commit;
