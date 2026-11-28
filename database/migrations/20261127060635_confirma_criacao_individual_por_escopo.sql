begin;

CREATE OR REPLACE FUNCTION integracao_privada.confirmar_criacao_grupo_whatsapp(p_operacao_id uuid, p_worker_id uuid, p_lease_token uuid, p_resultado jsonb, p_execucao_id uuid, p_identidade uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_op public.operacoes_criacao_grupo_whatsapp%rowtype;
  v_grupo_id uuid;
  v_aluno record;
  v_turma uuid;
  v_recibo jsonb;
begin
  select turma_id into v_turma from public.operacoes_criacao_grupo_whatsapp where id = p_operacao_id and execucao_integracao_id is not distinct from p_execucao_id
    and executor_integracao_lease_id is not distinct from p_identidade;
  if not found then raise exception 'Operacao de criacao sem lease valido.'; end if;
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(v_turma::text,0));

  select * into v_op
  from public.operacoes_criacao_grupo_whatsapp
  where id = p_operacao_id and execucao_integracao_id is not distinct from p_execucao_id
    and executor_integracao_lease_id is not distinct from p_identidade
  for update;

  if not found then raise exception 'Operacao de criacao sem lease valido.'; end if;
  if p_execucao_id is not null then
    perform integracao_privada.verificar_executor(p_execucao_id);
    if p_worker_id is null or p_lease_token is null
      or v_op.ambiente_criacao is distinct from 'INTEGRACAO'
      or v_op.chamada_externa_iniciada_em is null or v_op.referencia_criacao is null
      or p_resultado->>'execucao_id' is distinct from p_execucao_id::text
      or p_resultado->>'operacao_id' is distinct from v_op.id::text
      or p_resultado->>'referencia' is distinct from v_op.referencia_criacao
      or p_resultado->>'addressing_mode' is distinct from 'pn'
      or p_resultado->'bot'->>'jid' is distinct from v_op.conta_criacao then
      raise exception using errcode='42501',message='Confirmação de criação indisponível.';
    end if;
    v_recibo := jsonb_build_object('worker',p_worker_id,'executor',p_identidade,
      'hash',encode(sha256(convert_to(p_lease_token::text,'UTF8')),'hex'),'evidencia',p_resultado);
    if v_op.status='concluida' then
      if v_op.resultado->'confirmacao_integracao' = v_recibo then return v_op.grupo_whatsapp_id; end if;
      raise exception using errcode='42501',message='Confirmação de criação indisponível.';
    end if;
  end if;

  if v_op.status <> 'grupo_criado'
     or v_op.worker_id is distinct from p_worker_id
     or v_op.lease_token is distinct from p_lease_token
     or v_op.lease_expires_at is null
     or v_op.lease_expires_at <= pg_catalog.clock_timestamp() then
    raise exception 'Operacao de criacao sem lease valido.';
  end if;

  if p_resultado is null
     or pg_catalog.jsonb_typeof(p_resultado) <> 'object'
     or coalesce((p_resultado->>'consulta_conclusiva')::boolean, false) is not true
     or coalesce((p_resultado->>'participante_inicial_confirmado')::boolean, false) is not true
     or p_resultado->>'grupo_jid' is distinct from v_op.whatsapp_group_jid
     or p_resultado->>'aluno_id' is distinct from v_op.primeiro_aluno_id::text
     or v_op.primeiro_jid_planejado is null
     or p_resultado->>'participante_jid_planejado' is distinct from v_op.primeiro_jid_planejado
     or not coalesce(
       p_resultado->'bot'->>'papel' in ('admin','superadmin') and
       case p_resultado->>'addressing_mode'
         when 'pn' then p_resultado->'bot'->>'jid' ~ '^[1-9][0-9]{7,14}@s[.]whatsapp[.]net$'
           and p_resultado->'bot'->>'jid' <> v_op.primeiro_jid_planejado
         when 'lid' then p_resultado->'bot'->>'jid' ~ '^[0-9]+@lid$'
         else false end, false) then
    raise exception 'A confirmacao exige consulta conclusiva do grupo e presenca do primeiro aluno.';
  end if;

  if not exists (
    select 1 from integracao_privada.elegiveis_criacao_grupo_multipla(v_op.turma_id,p_execucao_id) e
    where (e.aluno_id,e.matricula_id,e.pagamento_id,e.jid)=
      (v_op.primeiro_aluno_id,v_op.primeira_matricula_id,v_op.primeiro_pagamento_id,v_op.primeiro_jid_planejado)
  ) then raise exception 'Primeiro aluno perdeu a elegibilidade antes da confirmacao.'; end if;

  -- A criacao so chega aqui depois de consulta conclusiva que comprova
  -- a presenca do primeiro aluno. A autorizacao operacional e concedida
  -- nesta mesma transacao para evitar bloquear a fila que confirmara o acesso.
  insert into public.grupos_whatsapp (
    turma_id, nome, whatsapp_group_id, ativo, autorizado,
    disponivel_no_whatsapp, modo_operacao, autorizado_em, ultima_verificacao_em, execucao_integracao_id
  ) values (
    null, v_op.nome_grupo, v_op.whatsapp_group_jid, true, true,
    true, 'operacao_controlada', pg_catalog.now(), pg_catalog.now(), p_execucao_id
  )
  on conflict (whatsapp_group_id) where whatsapp_group_id is not null
  do nothing
  returning id into v_grupo_id;

  if v_grupo_id is null then
    select g.id into v_grupo_id
    from public.grupos_whatsapp g
    where g.execucao_integracao_id is not distinct from p_execucao_id and g.whatsapp_group_id = v_op.whatsapp_group_jid
      and g.ativo = true
      and g.autorizado = true
      and g.disponivel_no_whatsapp = true
      and g.modo_operacao = 'operacao_controlada';

    if v_grupo_id is null then
      raise exception 'JID ja cadastrado em grupo inativo ou sem autorizacao operacional; reconciliacao manual necessaria.';
    end if;
  end if;

  if exists (
    select 1
    from public.turmas_grupos_whatsapp tg
    where tg.execucao_integracao_id is not distinct from p_execucao_id and tg.turma_id = v_op.turma_id and tg.ativo = true
      and tg.grupo_whatsapp_id <> v_grupo_id
  ) then
    raise exception 'A turma ja possui outro grupo ativo.';
  end if;

  insert into public.turmas_grupos_whatsapp (turma_id, grupo_whatsapp_id, ativo, execucao_integracao_id)
  values (v_op.turma_id, v_grupo_id, true, p_execucao_id)
  on conflict (turma_id, grupo_whatsapp_id)
  do update set ativo = true, updated_at = pg_catalog.now();

  -- Cria a fila de inclusao para todos os alunos elegiveis. O primeiro ja
  -- esta fisicamente no grupo; o worker normal confirmara sua presenca e
  -- concedera o periodo. Os demais serao incluidos pelo mesmo worker.
  for v_aluno in
    select distinct on (e.aluno_id) e.aluno_id,e.matricula_id,e.pagamento_id
    from integracao_privada.elegiveis_criacao_grupo_multipla(v_op.turma_id,p_execucao_id) e
    order by e.aluno_id,e.pago_em desc,e.pagamento_id
  loop
    insert into public.participacoes_grupo (aluno_id, grupo_id, status, execucao_integracao_id)
    values (v_aluno.aluno_id, v_grupo_id, 'pendente', p_execucao_id)
    on conflict (aluno_id, grupo_id) do nothing;

    insert into public.operacoes_grupo_whatsapp (
      pagamento_id, matricula_id, aluno_id, grupo_id,
      acao, status, tipo_concessao, execucao_integracao_id
    ) values (
      v_aluno.pagamento_id, v_aluno.matricula_id, v_aluno.aluno_id, v_grupo_id,
      'adicionar', 'pendente', 'primeira_concessao', p_execucao_id
    )
    on conflict (pagamento_id, grupo_id, acao) do nothing;
  end loop;

  update public.operacoes_criacao_grupo_whatsapp
  set status = 'concluida',
      grupo_whatsapp_id = v_grupo_id,
      resultado = coalesce(v_op.resultado, '{}'::jsonb)
        || pg_catalog.jsonb_build_object('confirmacao', p_resultado)
        || case when v_recibo is null then '{}'::jsonb else jsonb_build_object('confirmacao_integracao',v_recibo) end,
      worker_id = null, lease_token = null, lease_expires_at = null,
      concluido_em = pg_catalog.now(), updated_at = pg_catalog.now(),
      ultimo_erro = null
  where id = v_op.id and execucao_integracao_id is not distinct from p_execucao_id;

  return v_grupo_id;
end;
$function$;

revoke all on function integracao_privada.confirmar_criacao_grupo_whatsapp(uuid,uuid,uuid,jsonb,uuid,uuid)
  from public, anon, authenticated, service_role, magika_integracao;

create or replace function public.confirmar_criacao_grupo_whatsapp(
  p_operacao_id uuid,p_worker_id uuid,p_lease_token uuid,p_resultado jsonb
) returns uuid language sql security definer set search_path = '' as $$
  select integracao_privada.confirmar_criacao_grupo_whatsapp(
    p_operacao_id,p_worker_id,p_lease_token,p_resultado,null,null
  );
$$;

create function public.confirmar_criacao_individual_integracao(
  p_execucao_id uuid,p_operacao_id uuid,p_worker_id uuid,p_lease_token uuid,p_resultado jsonb
) returns uuid language plpgsql security definer set search_path = '' as $$
begin
  perform integracao_privada.verificar_executor(p_execucao_id);
  return integracao_privada.confirmar_criacao_grupo_whatsapp(
    p_operacao_id,p_worker_id,p_lease_token,p_resultado,p_execucao_id,auth.uid()
  );
end;
$$;
revoke all on function public.confirmar_criacao_individual_integracao(uuid,uuid,uuid,uuid,jsonb)
  from public, anon, authenticated, service_role, magika_integracao;
grant execute on function public.confirmar_criacao_individual_integracao(uuid,uuid,uuid,uuid,jsonb)
  to magika_integracao;

commit;
