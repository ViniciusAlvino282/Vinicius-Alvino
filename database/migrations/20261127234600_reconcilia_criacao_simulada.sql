begin;

CREATE OR REPLACE FUNCTION integracao_privada.confirmar_criacao_grupo_whatsapp(p_operacao_id uuid, p_worker_id uuid, p_lease_token uuid, p_resultado jsonb, p_execucao_id uuid, p_identidade uuid, p_administrador uuid)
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
    if p_administrador is null then
      perform integracao_privada.verificar_executor(p_execucao_id);
    end if;
    if (p_administrador is null and (p_worker_id is null or p_lease_token is null))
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

  if p_administrador is not null then
    if p_execucao_id is null or v_op.status <> 'indeterminada' then
      raise exception 'Estado administrativo da criação incompatível.';
    end if;
  elsif v_op.status <> 'grupo_criado'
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
        || case when v_recibo is null then '{}'::jsonb else jsonb_build_object('confirmacao_integracao',v_recibo) end
        || case when p_administrador is null then '{}'::jsonb else
          jsonb_build_object('reconciliacao_administrativa',p_resultado->'reconciliacao_administrativa') end,
      worker_id = null, lease_token = null, lease_expires_at = null,
      concluido_em = pg_catalog.now(), updated_at = pg_catalog.now(),
      ultimo_erro = null
  where id = v_op.id and execucao_integracao_id is not distinct from p_execucao_id;

  return v_grupo_id;
end;
$function$;

revoke all on function integracao_privada.confirmar_criacao_grupo_whatsapp(uuid,uuid,uuid,jsonb,uuid,uuid,uuid)
  from public, anon, authenticated, service_role, magika_integracao, magika_simulador, magika_integracao_api;

CREATE OR REPLACE FUNCTION integracao_privada.confirmar_criacao_grupo_whatsapp(p_operacao_id uuid, p_worker_id uuid, p_lease_token uuid, p_resultado jsonb, p_execucao_id uuid, p_identidade uuid)
returns uuid language sql security definer set search_path = '' as $$
  select integracao_privada.confirmar_criacao_grupo_whatsapp(p_operacao_id,p_worker_id,p_lease_token,p_resultado,p_execucao_id,p_identidade,null);
$$;

CREATE OR REPLACE FUNCTION integracao_privada.confirmar_criacao_grupo_whatsapp_multipla(p_operacao_id uuid, p_worker_id uuid, p_lease_token uuid, p_resultado jsonb, p_execucao_id uuid, p_identidade uuid, p_administrador uuid)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  op public.operacoes_criacao_grupo_whatsapp%rowtype;
  turma uuid;
  grupo uuid;
  item record;
  inclusao uuid;
  token uuid;
  evidencias jsonb;
  historico jsonb;
  quantidade integer;
  recibo jsonb;
begin
  select o.turma_id into strict turma from public.operacoes_criacao_grupo_whatsapp o where o.id = p_operacao_id and o.execucao_integracao_id is not distinct from p_execucao_id and o.executor_integracao_lease_id is not distinct from p_identidade;
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(turma::text, 0));
  select * into strict op from public.operacoes_criacao_grupo_whatsapp where id = p_operacao_id and execucao_integracao_id is not distinct from p_execucao_id
    and executor_integracao_lease_id is not distinct from p_identidade for update;

  if p_execucao_id is not null then
    if p_administrador is null then
      perform integracao_privada.verificar_executor(p_execucao_id);
    end if;
    if (p_administrador is null and (p_worker_id is null or p_lease_token is null)) or op.ambiente_criacao is distinct from 'INTEGRACAO'
      or p_resultado->>'execucao_id' is distinct from p_execucao_id::text
      or p_resultado->>'operacao_id' is distinct from op.id::text
      or p_resultado->>'referencia' is distinct from op.referencia_criacao
      or p_resultado->>'addressing_mode' is distinct from 'pn'
      or p_resultado->'bot'->>'jid' is distinct from op.conta_criacao then
      raise exception using errcode='42501',message='Confirmação múltipla indisponível.';
    end if;
  end if;

  recibo := case when p_execucao_id is null then pg_catalog.jsonb_build_object('worker',p_worker_id,'lease',p_lease_token,'evidencia',p_resultado) else pg_catalog.jsonb_build_object('worker',p_worker_id,'executor',p_identidade,'hash',encode(sha256(convert_to(p_lease_token::text,'UTF8')),'hex'),'evidencia',p_resultado) end;
  if op.status in ('concluida', 'indeterminada') and op.resultado->'confirmacao_multipla' =
      recibo then
    return case when op.status = 'concluida' then 'confirmado' else 'indeterminada' end;
  end if;

  if p_administrador is not null then
    if p_execucao_id is null or op.status <> 'indeterminada' then
      raise exception 'Estado administrativo da criação incompatível.';
    end if;
  elsif op.status <> 'grupo_criado' or op.worker_id is distinct from p_worker_id
    or op.lease_token is distinct from p_lease_token or op.lease_expires_at is null
    or op.lease_expires_at <= pg_catalog.clock_timestamp() or op.chamada_externa_iniciada_em is null then
    raise exception 'Criacao multipla sem lease valido.';
  end if;

  evidencias := p_resultado->'participantes';
  select count(*) into quantidade from public.participantes_criacao_grupo_whatsapp where operacao_criacao_id = op.id;
  if quantidade = 0 or p_resultado->>'grupo_jid' is distinct from op.whatsapp_group_jid
    or pg_catalog.jsonb_typeof(evidencias) is distinct from 'array' then
    raise exception 'Evidencias da criacao multipla invalidas.';
  end if;
  if pg_catalog.jsonb_array_length(evidencias) <> quantidade or exists (
    select 1 from pg_catalog.jsonb_array_elements(evidencias) e
    where coalesce(e->>'status', '') not in ('presente','ausente','inconclusivo')
       or (e->>'status' = 'ausente' and e->'lista_comparavel' is distinct from 'true'::jsonb)
       or (e->>'status' in ('presente','ausente') and not coalesce(case p_resultado->>'addressing_mode'
           when 'pn' then exists (select 1 from public.participantes_criacao_grupo_whatsapp p
             where p.operacao_criacao_id = op.id and p.aluno_id::text = e->>'aluno_id'
               and p.jid_planejado = e->>'identificador')
           when 'lid' then e->>'identificador' ~ '^[0-9]+@lid$'
           else false end, false))
       or (e->>'status' = 'presente' and e->>'identificador' = p_resultado->'bot'->>'jid')
       or not exists (select 1 from public.participantes_criacao_grupo_whatsapp p
         where p.operacao_criacao_id = op.id and p.aluno_id::text = e->>'aluno_id')
  ) or exists (select 1 from pg_catalog.jsonb_array_elements(evidencias) e
    where e->>'status' in ('presente','ausente') group by e->>'identificador' having count(*) > 1
  ) or (select count(distinct e->>'aluno_id') from pg_catalog.jsonb_array_elements(evidencias) e) <> quantidade then
    raise exception 'Informe uma evidencia para cada participante reservado.';
  end if;

  update public.participantes_criacao_grupo_whatsapp p set status = e->>'status'
  from pg_catalog.jsonb_array_elements(evidencias) e
  where p.operacao_criacao_id = op.id and p.aluno_id::text = e->>'aluno_id';

  update public.participantes_criacao_grupo_whatsapp p set status = 'inconclusivo'
  where p.operacao_criacao_id = op.id and not exists (
    select 1 from integracao_privada.elegiveis_criacao_grupo_multipla(turma,p_execucao_id) e
    where (e.aluno_id, e.matricula_id, e.pagamento_id, e.jid) =
          (p.aluno_id, p.matricula_id, p.pagamento_id, p.jid_planejado)
  );

  select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object('aluno_id', p.aluno_id, 'status', p.status) order by p.ordem)
  into evidencias from public.participantes_criacao_grupo_whatsapp p where p.operacao_criacao_id = op.id;
  historico := coalesce(op.resultado->'evidencias_criacao_multipla', '[]'::jsonb) ||
    pg_catalog.jsonb_build_array(pg_catalog.jsonb_build_object(
      'registrado_em', pg_catalog.now(), 'participantes', evidencias
    ));

  if not coalesce(
      p_resultado->'bot'->>'papel' in ('admin', 'superadmin') and
      case p_resultado->>'addressing_mode'
        when 'pn' then p_resultado->'bot'->>'jid' ~ '^[1-9][0-9]{7,14}@s[.]whatsapp[.]net$'
        when 'lid' then p_resultado->'bot'->>'jid' ~ '^[0-9]+@lid$'
        else false
      end, false)
    or exists (
      select 1 from public.participantes_criacao_grupo_whatsapp
      where operacao_criacao_id = op.id and status = 'inconclusivo'
    )
    or not exists (
      select 1 from public.participantes_criacao_grupo_whatsapp
      where operacao_criacao_id = op.id and status = 'presente'
    ) then
    update public.operacoes_criacao_grupo_whatsapp
    set status = 'indeterminada', worker_id = null, lease_token = null, lease_expires_at = null,
      ultimo_erro = 'Administracao ou presenca inicial insuficiente; reconciliacao obrigatoria.',
      resultado = op.resultado || pg_catalog.jsonb_build_object(
        'evidencias_criacao_multipla', historico,
        'confirmacao_multipla', recibo
      ),
      updated_at = pg_catalog.now()
    where id = op.id and execucao_integracao_id is not distinct from p_execucao_id;
    return 'indeterminada';
  end if;

  if exists (select 1 from public.turmas_grupos_whatsapp where turma_id = turma and ativo) then
    raise exception 'A turma ja possui um grupo ativo.';
  end if;

  -- Um JID preexistente pode pertencer a outra turma. Nunca reutiliza implicitamente.
  insert into public.grupos_whatsapp (
    nome, whatsapp_group_id, ativo, autorizado, disponivel_no_whatsapp,
    modo_operacao, autorizado_em, ultima_verificacao_em, execucao_integracao_id
  ) values (
    op.nome_grupo, op.whatsapp_group_jid, true, true, true,
    'operacao_controlada', pg_catalog.now(), pg_catalog.now(), p_execucao_id
  ) returning id into grupo;

  insert into public.turmas_grupos_whatsapp (turma_id, grupo_whatsapp_id, ativo, execucao_integracao_id)
  values (turma, grupo, true, p_execucao_id);

  for item in
    select distinct on (e.aluno_id) e.aluno_id, e.matricula_id, e.pagamento_id,
      coalesce(p.status, 'ausente') as presenca
    from integracao_privada.elegiveis_criacao_grupo_multipla(turma,p_execucao_id) e
    left join public.participantes_criacao_grupo_whatsapp p
      on p.operacao_criacao_id = op.id and p.aluno_id = e.aluno_id
    where p.aluno_id is not null or not exists (
      select 1 from public.participantes_criacao_grupo_whatsapp q
      where q.operacao_criacao_id = op.id and q.jid_planejado = e.jid
    )
    order by e.aluno_id, (e.pagamento_id is not distinct from p.pagamento_id) desc,
      e.pago_em desc, e.pagamento_id
  loop
    insert into public.participacoes_grupo (aluno_id, grupo_id, status, execucao_integracao_id)
    values (item.aluno_id, grupo, 'pendente', p_execucao_id)
    on conflict (aluno_id, grupo_id) do nothing;

    inclusao := null;
    insert into public.operacoes_grupo_whatsapp (
      pagamento_id, matricula_id, aluno_id, grupo_id, acao, status, tipo_concessao, execucao_integracao_id
    )
    select item.pagamento_id, item.matricula_id, item.aluno_id, grupo, 'adicionar', 'pendente', 'primeira_concessao', p_execucao_id
    where not exists (
      select 1 from public.operacoes_grupo_whatsapp o
      where o.aluno_id = item.aluno_id and o.grupo_id = grupo and o.acao = 'adicionar'
        and o.status in ('pendente','processando','falha','indeterminada')
    )
    on conflict (pagamento_id, grupo_id, acao) do nothing
    returning id into inclusao;

    if item.presenca = 'presente' then
      if inclusao is null then raise exception 'Operacao equivalente ja existe para participante presente.'; end if;
      if p_administrador is null then
        select r.lease_token into strict token
        from integracao_privada.reivindicar_inclusao_especifica(p_worker_id,inclusao,240,p_execucao_id,p_identidade) r;
        perform integracao_privada.confirmar_inclusao_grupo_whatsapp(inclusao,p_worker_id,token,null,
          '{"consulta_conclusiva":true,"consulta_whatsapp_confirmada":true,"membro_encontrado":true,"membro_ja_estava_no_grupo":true,"origem":"criacao_multipla"}'::jsonb || case when p_execucao_id is null then '{}'::jsonb else jsonb_build_object('execucao_id',p_execucao_id,'operacao_id',inclusao) end,p_execucao_id,p_identidade,true);
      else
        perform integracao_privada.confirmar_inclusao_grupo_whatsapp(inclusao,null,null,null,
          jsonb_build_object('execucao_id',p_execucao_id,'operacao_id',inclusao,
            'consulta_whatsapp_confirmada',true,'membro_encontrado',true,'membro_ja_estava_no_grupo',true,
            'origem','criacao_multipla_administrativa','administrador_id',p_administrador,
            'executor_original_id',p_identidade),
          p_execucao_id,null,true,p_administrador);
      end if;
    end if;
  end loop;

  update public.operacoes_criacao_grupo_whatsapp
  set status = 'concluida', grupo_whatsapp_id = grupo, worker_id = null, lease_token = null,
    lease_expires_at = null, concluido_em = pg_catalog.now(), updated_at = pg_catalog.now(), ultimo_erro = null,
    resultado = op.resultado || pg_catalog.jsonb_build_object(
      'evidencias_criacao_multipla', historico,
      'confirmacao_multipla', recibo
    ) || case when p_administrador is null then '{}'::jsonb else
      jsonb_build_object('reconciliacao_administrativa',p_resultado->'reconciliacao_administrativa') end
  where id = op.id and execucao_integracao_id is not distinct from p_execucao_id;
  return 'confirmado';
end $function$;

revoke all on function integracao_privada.confirmar_criacao_grupo_whatsapp_multipla(uuid,uuid,uuid,jsonb,uuid,uuid,uuid)
  from public, anon, authenticated, service_role, magika_integracao, magika_simulador, magika_integracao_api;

CREATE OR REPLACE FUNCTION integracao_privada.confirmar_criacao_grupo_whatsapp_multipla(p_operacao_id uuid, p_worker_id uuid, p_lease_token uuid, p_resultado jsonb, p_execucao_id uuid, p_identidade uuid)
returns text language sql security definer set search_path = '' as $$
  select integracao_privada.confirmar_criacao_grupo_whatsapp_multipla(p_operacao_id,p_worker_id,p_lease_token,p_resultado,p_execucao_id,p_identidade,null);
$$;

create table integracao_privada.observacoes_criacao_simulada (
  id uuid primary key default gen_random_uuid(),
  grupo_evento_id uuid not null references integracao_privada.grupos_simulados(evento_id),
  metadados jsonb not null,
  observado_em timestamptz not null default clock_timestamp()
);
alter table integracao_privada.observacoes_criacao_simulada enable row level security;
revoke all on integracao_privada.observacoes_criacao_simulada
  from public, anon, authenticated, service_role, magika_integracao, magika_simulador, magika_integracao_api;

create function integracao_privada.observar_criacao_simulada(p_execucao_id uuid,p_operacao_id uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  efeito integracao_privada.efeitos_criacao_simulada%rowtype;
  observacao uuid;
begin
  select e.* into efeito from integracao_privada.efeitos_criacao_simulada e
    join integracao_privada.grupos_simulados g on g.evento_id=e.id
    where e.execucao_id=p_execucao_id and e.operacao_id=p_operacao_id for update of g;
  if not found then return null; end if;
  insert into integracao_privada.observacoes_criacao_simulada(grupo_evento_id,metadados)
    values (efeito.id,integracao_privada.consultar_grupo_simulado(p_execucao_id,efeito.jid))
    returning id into observacao;
  return jsonb_build_object('observacaoId',observacao,'eventoId',efeito.id,'namespaceId',efeito.namespace_id);
end;
$$;
revoke all on function integracao_privada.observar_criacao_simulada(uuid,uuid)
  from public, anon, authenticated, service_role, magika_integracao, magika_integracao_api;
grant execute on function integracao_privada.observar_criacao_simulada(uuid,uuid) to magika_simulador;

create function public.reconciliar_criacao_integracao(p_execucao_id uuid,p_operacao_id uuid,p_observacao_id uuid)
returns text language plpgsql security definer set search_path = '' as $$
declare
  ator uuid := integracao_privada.identidade('administrador');
  op public.operacoes_criacao_grupo_whatsapp%rowtype;
  prova integracao_privada.observacoes_criacao_simulada%rowtype;
  efeito integracao_privada.efeitos_criacao_simulada%rowtype;
  participantes jsonb;
  evidencia jsonb;
  retorno text;
begin
  perform 1 from integracao_privada.execucoes where id=p_execucao_id
    and criada_por=ator and status in ('ativa','encerrando') for share;
  if not found then raise exception using errcode='42501',message='Execução indisponível.'; end if;
  select e.* into efeito from integracao_privada.efeitos_criacao_simulada e
    join integracao_privada.observacoes_criacao_simulada o on o.grupo_evento_id=e.id
    where e.execucao_id=p_execucao_id and e.operacao_id=p_operacao_id and o.id=p_observacao_id;
  if not found then return 'indeterminada'; end if;
  retorno := integracao_privada.recuperar_jid_criacao_integracao(
    p_execucao_id,p_operacao_id,efeito.namespace_id,efeito.id,true);
  if retorno not in ('jid_recuperado','jid_ja_persistido') then return 'indeterminada'; end if;
  select * into strict op from public.operacoes_criacao_grupo_whatsapp
    where id=p_operacao_id and execucao_integracao_id=p_execucao_id for update;
  if op.status='concluida' and op.resultado->'reconciliacao_administrativa'->>'observacao_id'=p_observacao_id::text then
    return 'confirmado';
  end if;
  if op.status<>'indeterminada' then return 'operacao_nao_reconciliavel'; end if;
  perform 1 from integracao_privada.grupos_simulados where evento_id=efeito.id for update;
  if not found then return 'indeterminada'; end if;
  select * into strict prova from integracao_privada.observacoes_criacao_simulada where id=p_observacao_id;
  if prova.observado_em<efeito.retornado_em
    or prova.metadados is distinct from integracao_privada.consultar_grupo_simulado(p_execucao_id,efeito.jid)
    or exists(select 1 from integracao_privada.efeitos_mudanca_simulada e
      where e.grupo_evento_id=efeito.id and e.efetuado_em>=prova.observado_em)
    or exists(select 1 from integracao_privada.observacoes_criacao_simulada o
      where o.grupo_evento_id=efeito.id and o.observado_em>prova.observado_em)
    or not exists(select 1 from integracao_privada.participantes_simulados p
      where p.evento_id=efeito.id and p.pn=op.conta_criacao and p.administrador) then
    return 'indeterminada';
  end if;
  evidencia := jsonb_build_object('execucao_id',p_execucao_id,'operacao_id',op.id,
    'referencia',op.referencia_criacao,'grupo_jid',efeito.jid,'addressing_mode','pn',
    'bot',jsonb_build_object('jid',op.conta_criacao,'papel','admin'),'observacao_id',prova.id,
    'reconciliacao_administrativa',jsonb_build_object('administrador_id',ator,'executor_original_id',efeito.origem_id,
      'observacao_id',prova.id,'evento_id',efeito.id,'namespace_id',efeito.namespace_id));
  select jsonb_agg(jsonb_build_object('aluno_id',p.aluno_id,'identificador',p.jid_planejado,
    'status',case when s.pn is not null then 'presente' else 'ausente' end,'lista_comparavel',true) order by p.ordem)
    into participantes from public.participantes_criacao_grupo_whatsapp p
    left join integracao_privada.participantes_simulados s
      on s.evento_id=efeito.id and s.pn=p.jid_planejado and not s.administrador
    where p.operacao_criacao_id=op.id and p.execucao_integracao_id=p_execucao_id;
  if participantes is not null then
    retorno := integracao_privada.confirmar_criacao_grupo_whatsapp_multipla(
      op.id,null,null,evidencia || jsonb_build_object('participantes',participantes),
      p_execucao_id,efeito.origem_id,ator);
    if retorno<>'confirmado' then return retorno; end if;
  else
    if not exists(select 1 from integracao_privada.participantes_simulados s
        where s.evento_id=efeito.id and s.pn=op.primeiro_jid_planejado and not s.administrador)
      or not exists(select 1 from integracao_privada.elegiveis_criacao_grupo_multipla(op.turma_id,p_execucao_id) e
        where (e.aluno_id,e.matricula_id,e.pagamento_id,e.jid)=
          (op.primeiro_aluno_id,op.primeira_matricula_id,op.primeiro_pagamento_id,op.primeiro_jid_planejado)) then
      return 'indeterminada';
    end if;
    perform integracao_privada.confirmar_criacao_grupo_whatsapp(op.id,null,null,evidencia || jsonb_build_object(
      'consulta_conclusiva',true,'participante_inicial_confirmado',true,
      'aluno_id',op.primeiro_aluno_id,'participante_jid_planejado',op.primeiro_jid_planejado),
      p_execucao_id,efeito.origem_id,ator);
  end if;
  return 'confirmado';
end;
$$;
revoke all on function public.reconciliar_criacao_integracao(uuid,uuid,uuid)
  from public, anon, authenticated, service_role, magika_simulador, magika_integracao_api;
grant execute on function public.reconciliar_criacao_integracao(uuid,uuid,uuid) to magika_integracao;

commit;
