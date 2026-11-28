begin;

CREATE OR REPLACE FUNCTION integracao_privada.marcar_inicio_criacao_grupo_whatsapp(p_operacao_id uuid, p_worker_id uuid, p_lease_token uuid, p_execucao_id uuid, p_identidade uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  perform 1 from public.operacoes_criacao_grupo_whatsapp
  where id = p_operacao_id and execucao_integracao_id is not distinct from p_execucao_id
    and executor_integracao_lease_id is not distinct from p_identidade
    and worker_id = p_worker_id and lease_token = p_lease_token
  for update;
  if not found then return false; end if;
  if p_execucao_id is not null then
    perform integracao_privada.verificar_executor(p_execucao_id);
  end if;

  update public.operacoes_criacao_grupo_whatsapp
  set chamada_externa_iniciada_em = pg_catalog.clock_timestamp(),
      updated_at = pg_catalog.clock_timestamp()
  where id = p_operacao_id and execucao_integracao_id is not distinct from p_execucao_id
    and executor_integracao_lease_id is not distinct from p_identidade
    and status = 'processando'
    and worker_id = p_worker_id
    and lease_token = p_lease_token
    and lease_expires_at > pg_catalog.clock_timestamp()
    and chamada_externa_iniciada_em is null
    and (p_execucao_id is null or ambiente_criacao = 'INTEGRACAO');

  return found;
end;
$function$;

revoke all on function integracao_privada.marcar_inicio_criacao_grupo_whatsapp(uuid,uuid,uuid,uuid,uuid) from public, anon, authenticated, service_role, magika_integracao;

CREATE OR REPLACE FUNCTION public.marcar_inicio_criacao_grupo_whatsapp(p_operacao_id uuid, p_worker_id uuid, p_lease_token uuid)
 RETURNS boolean
 LANGUAGE sql SECURITY DEFINER SET search_path TO ''
AS $function$
  select integracao_privada.marcar_inicio_criacao_grupo_whatsapp(p_operacao_id,p_worker_id,p_lease_token,null,null);
$function$;

CREATE FUNCTION public.marcar_inicio_criacao_grupo_whatsapp_integracao(p_execucao_id uuid, p_operacao_id uuid, p_worker_id uuid, p_lease_token uuid)
 RETURNS boolean
 LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
begin
  perform integracao_privada.verificar_executor(p_execucao_id);
  return integracao_privada.marcar_inicio_criacao_grupo_whatsapp(p_operacao_id,p_worker_id,p_lease_token,p_execucao_id,auth.uid());
end;
$function$;

revoke all on function public.marcar_inicio_criacao_grupo_whatsapp_integracao(uuid,uuid,uuid,uuid) from public, anon, authenticated, service_role, magika_integracao;

grant execute on function public.marcar_inicio_criacao_grupo_whatsapp_integracao(uuid,uuid,uuid,uuid) to magika_integracao;

CREATE OR REPLACE FUNCTION integracao_privada.preparar_correlacao_criacao_whatsapp(p_operacao_id uuid, p_worker_id uuid, p_lease_token uuid, p_referencia text, p_nome text, p_conta text, p_ambiente text, p_execucao_id uuid, p_identidade uuid)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare op public.operacoes_criacao_grupo_whatsapp%rowtype;
begin
  if (p_execucao_id is null and p_ambiente = 'INTEGRACAO')
    or (p_execucao_id is not null and p_ambiente is distinct from 'INTEGRACAO') then return 'bloqueado'; end if;
  select * into op from public.operacoes_criacao_grupo_whatsapp where id = p_operacao_id and execucao_integracao_id is not distinct from p_execucao_id
    and executor_integracao_lease_id is not distinct from p_identidade for update;
  if not found or op.worker_id is distinct from p_worker_id or op.lease_token is distinct from p_lease_token
    or op.lease_token is null or op.lease_expires_at is null or op.lease_expires_at <= clock_timestamp() or op.status <> 'processando'
    or op.chamada_externa_iniciada_em is not null then return 'bloqueado'; end if;
  if p_execucao_id is not null then
    perform integracao_privada.verificar_executor(p_execucao_id);
  end if;
  if p_referencia is null or p_nome is null or p_conta is null or p_ambiente is null then return 'bloqueado'; end if;
  if op.referencia_criacao is not null then
    if row(op.referencia_criacao,op.nome_enviado,op.conta_criacao,op.ambiente_criacao)
      is not distinct from row(p_referencia,p_nome,p_conta,p_ambiente) then return 'preparado'; end if;
    return 'bloqueado';
  end if;
  begin
    update public.operacoes_criacao_grupo_whatsapp set referencia_criacao=p_referencia,
      nome_enviado=p_nome, conta_criacao=p_conta, ambiente_criacao=p_ambiente where id = p_operacao_id and execucao_integracao_id is not distinct from p_execucao_id
    and executor_integracao_lease_id is not distinct from p_identidade;
  exception when unique_violation then return 'colisao';
  end;
  return 'preparado';
end $function$;

revoke all on function integracao_privada.preparar_correlacao_criacao_whatsapp(uuid,uuid,uuid,text,text,text,text,uuid,uuid) from public, anon, authenticated, service_role, magika_integracao;

CREATE OR REPLACE FUNCTION public.preparar_correlacao_criacao_whatsapp(p_operacao_id uuid, p_worker_id uuid, p_lease_token uuid, p_referencia text, p_nome text, p_conta text, p_ambiente text)
 RETURNS text
 LANGUAGE sql SECURITY DEFINER SET search_path TO ''
AS $function$
  select integracao_privada.preparar_correlacao_criacao_whatsapp(p_operacao_id,p_worker_id,p_lease_token,p_referencia,p_nome,p_conta,p_ambiente,null,null);
$function$;

CREATE FUNCTION public.preparar_correlacao_criacao_whatsapp_integracao(p_execucao_id uuid, p_operacao_id uuid, p_worker_id uuid, p_lease_token uuid, p_referencia text, p_nome text, p_conta text, p_ambiente text)
 RETURNS text
 LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
begin
  perform integracao_privada.verificar_executor(p_execucao_id);
  return integracao_privada.preparar_correlacao_criacao_whatsapp(p_operacao_id,p_worker_id,p_lease_token,p_referencia,p_nome,p_conta,p_ambiente,p_execucao_id,auth.uid());
end;
$function$;

revoke all on function public.preparar_correlacao_criacao_whatsapp_integracao(uuid,uuid,uuid,uuid,text,text,text,text) from public, anon, authenticated, service_role, magika_integracao;

grant execute on function public.preparar_correlacao_criacao_whatsapp_integracao(uuid,uuid,uuid,uuid,text,text,text,text) to magika_integracao;

CREATE OR REPLACE FUNCTION integracao_privada.marcar_falha_criacao_grupo_whatsapp(p_operacao_id uuid, p_worker_id uuid, p_lease_token uuid, p_motivo text, p_execucao_id uuid, p_identidade uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  perform 1 from public.operacoes_criacao_grupo_whatsapp
  where id=p_operacao_id and execucao_integracao_id is not distinct from p_execucao_id
    and executor_integracao_lease_id is not distinct from p_identidade
    and worker_id=p_worker_id and lease_token=p_lease_token
  for update;
  if not found then return false; end if;
  if p_execucao_id is not null then
    perform integracao_privada.verificar_executor(p_execucao_id);
  end if;

  update public.operacoes_criacao_grupo_whatsapp
  set status = 'falha',
      ultimo_erro = pg_catalog.left(coalesce(p_motivo, 'Falha sem detalhe.'), 2000),
      worker_id = null, lease_token = null, lease_expires_at = null,
      updated_at = pg_catalog.now()
  where id = p_operacao_id and execucao_integracao_id is not distinct from p_execucao_id
    and executor_integracao_lease_id is not distinct from p_identidade
    and status = 'processando'
    and chamada_externa_iniciada_em is null
    and worker_id = p_worker_id
    and lease_token = p_lease_token
    and lease_expires_at > pg_catalog.clock_timestamp();

  return found;
end;
$function$;

create function public.marcar_falha_criacao_grupo_whatsapp_integracao(
  p_execucao_id uuid, p_operacao_id uuid, p_worker_id uuid, p_lease_token uuid, p_motivo text
) returns boolean language plpgsql security definer set search_path = '' as $$
begin
  perform integracao_privada.verificar_executor(p_execucao_id);
  return integracao_privada.marcar_falha_criacao_grupo_whatsapp(
    p_operacao_id,p_worker_id,p_lease_token,p_motivo,p_execucao_id,auth.uid()
  );
end;
$$;
revoke all on function public.marcar_falha_criacao_grupo_whatsapp_integracao(uuid,uuid,uuid,uuid,text)
  from public, anon, authenticated, service_role, magika_integracao;
grant execute on function public.marcar_falha_criacao_grupo_whatsapp_integracao(uuid,uuid,uuid,uuid,text)
  to magika_integracao;

CREATE OR REPLACE FUNCTION public.marcar_indeterminada_criacao_grupo_whatsapp(p_operacao_id uuid, p_worker_id uuid, p_lease_token uuid, p_motivo text, p_whatsapp_group_jid text DEFAULT NULL::text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if p_whatsapp_group_jid is not null
     and p_whatsapp_group_jid !~ '^[[:alnum:]_.-]+@g[.]us$' then
    raise exception 'JID de grupo invalido.';
  end if;

  update public.operacoes_criacao_grupo_whatsapp
  set status = 'indeterminada',
      whatsapp_group_jid = coalesce(p_whatsapp_group_jid, whatsapp_group_jid),
      ultimo_erro = pg_catalog.left(coalesce(p_motivo, 'Resultado externo indeterminado.'), 2000),
      worker_id = null, lease_token = null, lease_expires_at = null,
      updated_at = pg_catalog.now()
  where id = p_operacao_id and execucao_integracao_id is null
    and status in ('processando', 'grupo_criado')
    and chamada_externa_iniciada_em is not null
    and worker_id = p_worker_id
    and lease_token = p_lease_token;

  return found;
end;
$function$;

CREATE OR REPLACE FUNCTION integracao_privada.transicionar_mutacao_whatsapp(p_operacao_id uuid, p_worker_id uuid, p_lease_token uuid, p_fase text, p_jid text, p_execucao_id uuid, p_identidade uuid, p_acao text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  op public.operacoes_grupo_whatsapp%rowtype;
  credencial text;
  instante timestamptz;
begin
  if p_worker_id is null or p_lease_token is null or p_fase is null then return false; end if;
  select * into op from public.operacoes_grupo_whatsapp where id=p_operacao_id and execucao_integracao_id is not distinct from p_execucao_id
    and (p_execucao_id is null or (acao=p_acao and executor_integracao_lease_id=p_identidade));
  if not found then return false; end if;
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(op.aluno_id::text||':'||op.grupo_id::text,0));
  select * into op from public.operacoes_grupo_whatsapp where id=p_operacao_id and execucao_integracao_id is not distinct from p_execucao_id
    and (p_execucao_id is null or (acao=p_acao and executor_integracao_lease_id=p_identidade)) for update;
  if not found then return false; end if;
  if p_execucao_id is not null and p_fase <> 'retorno' then
    perform integracao_privada.verificar_executor(p_execucao_id);
  end if;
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
end $function$;

revoke all on function integracao_privada.transicionar_mutacao_whatsapp(uuid,uuid,uuid,text,text,uuid,uuid,text)
  from public, anon, authenticated, service_role, magika_integracao;

create or replace function integracao_privada.transicionar_mutacao_whatsapp(
  p_operacao_id uuid,p_worker_id uuid,p_lease_token uuid,p_fase text,p_jid text,p_execucao_id uuid,p_identidade uuid
) returns boolean language sql security definer set search_path = '' as $$
  select integracao_privada.transicionar_mutacao_whatsapp(
    p_operacao_id,p_worker_id,p_lease_token,p_fase,p_jid,p_execucao_id,p_identidade,'remover'
  );
$$;

CREATE FUNCTION public.transicionar_inclusao_integracao(p_execucao_id uuid, p_operacao_id uuid, p_worker_id uuid, p_lease_token uuid, p_fase text, p_jid text DEFAULT NULL::text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
    p_operacao_id,p_worker_id,p_lease_token,p_fase,p_jid,p_execucao_id,executor,'adicionar'
  );
end;
$function$;

revoke all on function public.transicionar_inclusao_integracao(uuid,uuid,uuid,uuid,text,text)
  from public, anon, authenticated, service_role, magika_integracao;
grant execute on function public.transicionar_inclusao_integracao(uuid,uuid,uuid,uuid,text,text)
  to magika_integracao;

CREATE OR REPLACE FUNCTION public.proteger_criacao_grupo_multipla()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if not exists (select 1 from public.participantes_criacao_grupo_whatsapp where operacao_criacao_id = old.id and execucao_integracao_id is not distinct from old.execucao_integracao_id) then
    return new;
  end if;

  if old.chamada_externa_iniciada_em is null and new.chamada_externa_iniciada_em is not null
     and (old.lease_expires_at is null or old.lease_expires_at <= pg_catalog.clock_timestamp() or exists (
       select 1 from public.participantes_criacao_grupo_whatsapp p
       where p.operacao_criacao_id = old.id and execucao_integracao_id is not distinct from old.execucao_integracao_id and not exists (
         select 1 from integracao_privada.elegiveis_criacao_grupo_multipla(old.turma_id,old.execucao_integracao_id) e
         where (e.aluno_id, e.matricula_id, e.pagamento_id, e.jid) =
               (p.aluno_id, p.matricula_id, p.pagamento_id, p.jid_planejado)
       )
     )) then
    raise exception 'Um participante reservado perdeu elegibilidade, mudou de PN ou o lease expirou.';
  end if;

  if old.whatsapp_group_jid is not null and new.whatsapp_group_jid is distinct from old.whatsapp_group_jid then
    raise exception 'JID registrado da criacao multipla e imutavel.';
  end if;

  if new.status = 'concluida' and (new.resultado->'evidencias_criacao_multipla' is not distinct from
      old.resultado->'evidencias_criacao_multipla' or exists (
    select 1 from public.participantes_criacao_grupo_whatsapp
    where operacao_criacao_id = old.id and execucao_integracao_id is not distinct from old.execucao_integracao_id and status not in ('presente','ausente')
  )) then
    raise exception 'Criacao multipla exige evidencia conclusiva por participante.';
  end if;

  if old.status = 'indeterminada' and (new.status = 'falha' or
      (new.status = 'grupo_criado' and (old.whatsapp_group_jid is null or
       pg_catalog.current_setting('magika.reconciliacao_multipla', true) is distinct from old.id::text))) then
    raise exception 'Criacao multipla indeterminada exige reconciliacao propria.';
  end if;
  return new;
end $function$;

CREATE OR REPLACE FUNCTION public.revalidar_jid_criacao_individual()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if old.chamada_externa_iniciada_em is null and new.chamada_externa_iniciada_em is not null
     and not exists (select 1 from public.participantes_criacao_grupo_whatsapp p where p.operacao_criacao_id=old.id and p.execucao_integracao_id is not distinct from old.execucao_integracao_id)
     and not exists (
       select 1 from integracao_privada.elegiveis_criacao_grupo_multipla(old.turma_id,old.execucao_integracao_id) e
       where (e.aluno_id,e.matricula_id,e.pagamento_id,e.jid)=
         (old.primeiro_aluno_id,old.primeira_matricula_id,old.primeiro_pagamento_id,old.primeiro_jid_planejado)
     ) then raise exception 'Primeiro aluno perdeu elegibilidade ou mudou de PN antes do inicio.'; end if;
  return new;
end $function$;

commit;
