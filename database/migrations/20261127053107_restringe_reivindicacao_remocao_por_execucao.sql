begin;

-- A identidade autenticada acompanha o lease sem substituir worker ou token.
alter table public.operacoes_grupo_whatsapp
  add column executor_integracao_lease_id uuid references auth.users(id),
  add constraint executor_lease_apenas_integracao check (
    executor_integracao_lease_id is null or execucao_integracao_id is not null
  );


CREATE FUNCTION integracao_privada.reivindicar_remocao_especifica(p_worker_id uuid, p_operacao_id uuid, p_lease_segundos integer, p_execucao_id uuid, p_identidade uuid)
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
  where o.execucao_integracao_id is not distinct from p_execucao_id and o.id = p_operacao_id and o.acao = 'remover';

  if not found then
    raise exception 'Operação de remoção não encontrada.';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(v_aluno_id::text || ':' || v_grupo_id::text, 0)
  );

  update public.operacoes_grupo_whatsapp o
  set status = 'indeterminada',
      ultimo_erro = 'Lease expirado; resultado externo precisa ser reconciliado.',
      worker_id = null,
      lease_token = null,
      lease_expires_at = null,
      updated_at = pg_catalog.now()
  where o.execucao_integracao_id is not distinct from p_execucao_id and o.id = p_operacao_id
    and o.acao = 'remover'
    and o.status = 'processando'
    and (o.lease_expires_at is null or o.lease_expires_at <= pg_catalog.now());

  return query
  with candidato as (
    select o.id
    from public.operacoes_grupo_whatsapp o
    join lateral (
      select part.id, part.status
      from public.participacoes_grupo part
      where part.execucao_integracao_id is not distinct from p_execucao_id and part.aluno_id = o.aluno_id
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
    where o.execucao_integracao_id is not distinct from p_execucao_id and o.id = p_operacao_id
      and o.acao = 'remover'
      and o.status in ('pendente','falha')
      and o.agendada_para <= pg_catalog.now()
      and not exists (
        select 1 from public.periodos_acesso pa
        where pa.execucao_integracao_id is not distinct from p_execucao_id and pa.aluno_id = o.aluno_id
          and pa.grupo_id = o.grupo_id
          and pa.status in ('ativo','agendado')
          and pa.termina_em > pg_catalog.now()
      )
      and not exists (
        select 1 from public.operacoes_grupo_whatsapp addop
        where addop.execucao_integracao_id is not distinct from p_execucao_id and addop.aluno_id = o.aluno_id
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
        executor_integracao_lease_id = p_identidade,
        lease_token = pg_catalog.gen_random_uuid(),
        lease_expires_at = pg_catalog.now() + pg_catalog.make_interval(secs => p_lease_segundos),
        iniciado_em = pg_catalog.now(),
        updated_at = pg_catalog.now(),
        ultimo_erro = null
    from candidato c
    where o.execucao_integracao_id is not distinct from p_execucao_id and o.id = c.id
    returning o.*
  )
  select u.id, u.lease_token, u.lease_expires_at,
    part.id, a.id, a.telefone, g.id, g.whatsapp_group_id
  from atualizada u
  join lateral (
    select part.id
    from public.participacoes_grupo part
    where part.execucao_integracao_id is not distinct from p_execucao_id and part.aluno_id = u.aluno_id
      and part.grupo_id = u.grupo_id
    order by part.created_at desc, part.id desc
    limit 1
  ) part on true
  join public.alunos a on a.id = u.aluno_id
  join public.grupos_whatsapp g on g.id = u.grupo_id;
end;
$function$;

CREATE OR REPLACE FUNCTION public.reivindicar_remocao_especifica_grupo_whatsapp(p_worker_id uuid, p_operacao_id uuid, p_lease_segundos integer DEFAULT 180)
 RETURNS TABLE(operacao_id uuid, lease_token uuid, lease_expires_at timestamp with time zone, participacao_id uuid, aluno_id uuid, aluno_telefone text, grupo_id uuid, grupo_jid text)
 LANGUAGE sql SECURITY DEFINER SET search_path TO ''
AS $function$
  select * from integracao_privada.reivindicar_remocao_especifica(
    p_worker_id, p_operacao_id, p_lease_segundos, null, null
  );
$function$;

CREATE FUNCTION public.reivindicar_remocao_integracao(p_execucao_id uuid,p_worker_id uuid, p_operacao_id uuid, p_lease_segundos integer DEFAULT 180)
 RETURNS TABLE(operacao_id uuid, lease_token uuid, lease_expires_at timestamp with time zone, participacao_id uuid, aluno_id uuid, aluno_telefone text, grupo_id uuid, grupo_jid text)
 LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
begin
  perform integracao_privada.verificar_executor(p_execucao_id);
  return query select * from integracao_privada.reivindicar_remocao_especifica(
    p_worker_id, p_operacao_id, p_lease_segundos, p_execucao_id, auth.uid()
  );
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
  set status = 'indeterminada',
      ultimo_erro = 'Lease de remoção expirado; consulte os participantes antes de reconciliar.',
      worker_id = null,
      lease_token = null,
      lease_expires_at = null,
      updated_at = pg_catalog.now()
  where o.execucao_integracao_id is null and o.acao = 'remover'
    and o.status = 'processando'
    and o.lease_expires_at <= pg_catalog.now();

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
    where o.execucao_integracao_id is null and o.acao = 'remover'
      and o.status in ('pendente','falha')
      and o.agendada_para <= pg_catalog.now()
      and not exists (
        select 1
        from public.periodos_acesso pa
        where pa.execucao_integracao_id is null and pa.aluno_id = o.aluno_id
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
    where o.execucao_integracao_id is null and o.id = c.id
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

revoke all on function integracao_privada.reivindicar_remocao_especifica(uuid,uuid,integer,uuid,uuid)
  from public, anon, authenticated, service_role, magika_integracao;
revoke all on function public.reivindicar_remocao_integracao(uuid,uuid,uuid,integer)
  from public, anon, authenticated, service_role, magika_integracao;
grant execute on function public.reivindicar_remocao_integracao(uuid,uuid,uuid,integer)
  to magika_integracao;

create function integracao_privada.transicionar_mutacao_whatsapp(p_operacao_id uuid,p_worker_id uuid,p_lease_token uuid,
  p_fase text,p_jid text,p_execucao_id uuid,p_identidade uuid)
returns boolean language plpgsql security definer set search_path = '' as $$
declare
  op public.operacoes_grupo_whatsapp%rowtype;
  credencial text;
  instante timestamptz;
begin
  if p_worker_id is null or p_lease_token is null or p_fase is null then return false; end if;
  select * into op from public.operacoes_grupo_whatsapp where id=p_operacao_id and execucao_integracao_id is not distinct from p_execucao_id
    and (p_execucao_id is null or (acao='remover' and executor_integracao_lease_id=p_identidade));
  if not found then return false; end if;
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(op.aluno_id::text||':'||op.grupo_id::text,0));
  select * into op from public.operacoes_grupo_whatsapp where id=p_operacao_id and execucao_integracao_id is not distinct from p_execucao_id
    and (p_execucao_id is null or (acao='remover' and executor_integracao_lease_id=p_identidade)) for update;
  if not found then return false; end if;
  instante:=clock_timestamp();
  credencial:=encode(sha256(convert_to(p_lease_token::text,'UTF8')),'hex');

  if p_fase='retorno' then
    if op.status not in ('processando','indeterminada') or op.mutacao_inicio_em is null
       or op.mutacao_reconciliada_em is not null or op.mutacao_titular is distinct from p_worker_id
       or op.mutacao_credencial_hash is distinct from credencial then return false; end if;
    update public.operacoes_grupo_whatsapp set mutacao_retorno_em=coalesce(mutacao_retorno_em,instante),
      updated_at=instante where id=op.id and execucao_integracao_id is not distinct from p_execucao_id;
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
      updated_at=instante where id=op.id and execucao_integracao_id is not distinct from p_execucao_id;
    return true;
  elsif p_fase='iniciar' and op.mutacao_autorizada_em is not null and op.mutacao_pn=p_jid
    and op.mutacao_titular=p_worker_id and op.mutacao_credencial_hash=credencial then
    update public.operacoes_grupo_whatsapp set mutacao_inicio_em=instante,
      resultado=coalesce(resultado,'{}') || jsonb_build_object('inicio_mutacao_em',instante),
      updated_at=instante where id=op.id and execucao_integracao_id is not distinct from p_execucao_id;
    return true;
  end if;
  return false;
end $$;

create or replace function public.transicionar_mutacao_whatsapp(
  p_operacao_id uuid,p_worker_id uuid,p_lease_token uuid,p_fase text,p_jid text default null
) returns boolean language sql security definer set search_path = '' as $$
  select integracao_privada.transicionar_mutacao_whatsapp(
    p_operacao_id,p_worker_id,p_lease_token,p_fase,p_jid,null,null
  );
$$;

create function public.transicionar_remocao_integracao(
  p_execucao_id uuid,p_operacao_id uuid,p_worker_id uuid,p_lease_token uuid,p_fase text,p_jid text default null
) returns boolean language plpgsql security definer set search_path = '' as $$
declare
  executor uuid;
begin
  if p_execucao_id is null or p_fase is null or p_fase not in ('autorizar','iniciar','retorno') then
    return false;
  end if;
  if p_fase = 'retorno' then
    -- Somente o titular do marcador pode registrar o retorno após revogação.
    executor := integracao_privada.identidade('executor');
  else
    perform integracao_privada.verificar_executor(p_execucao_id);
    executor := auth.uid();
  end if;
  return integracao_privada.transicionar_mutacao_whatsapp(
    p_operacao_id,p_worker_id,p_lease_token,p_fase,p_jid,p_execucao_id,executor
  );
end;
$$;

revoke all on function integracao_privada.transicionar_mutacao_whatsapp(uuid,uuid,uuid,text,text,uuid,uuid)
  from public, anon, authenticated, service_role, magika_integracao;
revoke all on function public.transicionar_remocao_integracao(uuid,uuid,uuid,uuid,text,text)
  from public, anon, authenticated, service_role, magika_integracao;
grant execute on function public.transicionar_remocao_integracao(uuid,uuid,uuid,uuid,text,text)
  to magika_integracao;

commit;
