begin;

CREATE OR REPLACE FUNCTION integracao_privada.confirmar_inclusao_grupo_whatsapp(p_operacao_id uuid, p_worker_id uuid, p_lease_token uuid, p_id_externo text, p_resultado jsonb, p_execucao_id uuid, p_identidade uuid, p_presenca_criacao boolean)
 RETURNS TABLE(operacao_id uuid, participacao_id uuid, periodo_acesso_id uuid, inicio_em timestamp with time zone, termina_em timestamp with time zone, status_periodo text, foi_reinsercao boolean)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_op public.operacoes_grupo_whatsapp%rowtype;
  v_primeira record;
  v_g public.grupos_whatsapp%rowtype;
  v_part public.participacoes_grupo%rowtype;
  v_periodo public.periodos_acesso%rowtype;
  v_duracao integer;
  v_inicio timestamptz;
  v_fim timestamptz;
  v_fuso text;
  v_participacao_id uuid;
  v_periodo_id uuid;
  v_status_periodo text;
  v_reinsercao boolean := false;
  v_historico jsonb;
  v_evento jsonb;
  v_recibo_renovacao jsonb;
  v_plano jsonb;
begin
  select * into v_op
  from public.operacoes_grupo_whatsapp
  where id = p_operacao_id and execucao_integracao_id is not distinct from p_execucao_id
    and executor_integracao_lease_id is not distinct from p_identidade;
  if not found or v_op.acao <> 'adicionar' then
    raise exception 'Operacao de inclusao nao encontrada.';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(v_op.aluno_id::text || ':' || v_op.grupo_id::text, 0)
  );

  select * into v_op
  from public.operacoes_grupo_whatsapp
  where id = p_operacao_id and execucao_integracao_id is not distinct from p_execucao_id
    and executor_integracao_lease_id is not distinct from p_identidade
  for update;

  if not found then raise exception 'Operacao de inclusao nao encontrada.'; end if;
  if p_execucao_id is not null then
    perform integracao_privada.verificar_executor(p_execucao_id);
    if p_worker_id is null or p_lease_token is null
      or p_resultado->>'execucao_id' is distinct from p_execucao_id::text
      or p_resultado->>'operacao_id' is distinct from v_op.id::text
      or (not p_presenca_criacao and (
        v_op.mutacao_retorno_em is null or v_op.mutacao_titular is distinct from p_worker_id
        or v_op.mutacao_credencial_hash is distinct from encode(sha256(convert_to(p_lease_token::text,'UTF8')),'hex')
        or p_resultado->>'participante_jid' is distinct from v_op.mutacao_pn
      )) then
      raise exception using errcode='42501',message='Confirmação de inclusão indisponível.';
    end if;
  end if;
  if (p_execucao_id is not null or v_op.tipo_concessao in ('renovacao','reinsercao')) and p_worker_id is not null and p_lease_token is not null then
    v_recibo_renovacao := pg_catalog.jsonb_build_object(
      'worker', p_worker_id,
      'lease_sha256', pg_catalog.encode(pg_catalog.sha256(pg_catalog.convert_to(p_lease_token::text, 'UTF8')), 'hex')
    );
    if v_op.status = 'concluida'
       and v_op.resultado->'recibo_renovacao' = v_recibo_renovacao then
      v_evento := v_op.resultado->'confirmacoes'->-1;
      if v_evento->'evidencia_whatsapp' is not distinct from p_resultado
         and v_evento->>'id_externo' is not distinct from p_id_externo then
        return query select v_op.id, (v_evento->>'participacao_id')::uuid,
          (v_evento->>'periodo_acesso_id')::uuid, (v_evento->>'inicio_em')::timestamptz,
          (v_evento->>'termina_em')::timestamptz, v_evento->>'status_periodo',
          (v_evento->>'foi_reinsercao')::boolean;
        return;
      end if;
    end if;
  end if;

  if v_op.status <> 'processando'
     or v_op.worker_id is distinct from p_worker_id
     or v_op.lease_token is distinct from p_lease_token
     or v_op.lease_expires_at is null
     or v_op.lease_expires_at <= pg_catalog.clock_timestamp() then
    raise exception 'Lease invalido, expirado ou pertencente a outro worker.';
  end if;

  if p_resultado is null
     or pg_catalog.jsonb_typeof(p_resultado) <> 'object'
     or coalesce((p_resultado->>'consulta_whatsapp_confirmada')::boolean, false) is not true
     or coalesce((p_resultado->>'membro_encontrado')::boolean, false) is not true
     or not (
       coalesce((p_resultado->>'membro_ja_estava_no_grupo')::boolean, false)
       or coalesce((p_resultado->>'consulta_posterior_confirmada')::boolean, false)
     ) then
    raise exception 'A inclusao exige evidencia conclusiva de presenca atual no WhatsApp.';
  end if;

  select * into v_g
  from public.grupos_whatsapp g
  where g.execucao_integracao_id is not distinct from p_execucao_id and g.id = v_op.grupo_id and g.ativo = true and g.autorizado = true
    and g.disponivel_no_whatsapp = true
    and g.modo_operacao = 'operacao_controlada'
    and right(g.whatsapp_group_id, 5) = '@g.us';
  if not found then
    raise exception 'Grupo inativo, nao autorizado ou indisponivel.';
  end if;
  if p_execucao_id is not null and not p_presenca_criacao
    and p_resultado->>'grupo_jid' is distinct from v_g.whatsapp_group_id then
    raise exception using errcode='42501',message='Confirmação de inclusão indisponível.';
  end if;

  select * into v_part
  from public.participacoes_grupo
  where execucao_integracao_id is not distinct from p_execucao_id and aluno_id = v_op.aluno_id and grupo_id = v_op.grupo_id
  order by created_at desc, id desc
  limit 1
  for update;

  if v_op.tipo_concessao = 'renovacao' then
    v_plano := public.calcular_renovacao_whatsapp(v_op);
    if v_plano ? 'motivo' then
      raise exception 'Renovacao bloqueada: %.',v_plano->>'motivo';
    end if;
  end if;

  v_reinsercao := v_op.tipo_concessao = 'reinsercao'
    or (found and (v_part.status = 'removido' or v_part.saiu_em is not null));

  if found then
    update public.participacoes_grupo
    set status = 'membro',
        entrou_em = coalesce(entrou_em, pg_catalog.now()),
        saiu_em = null,
        reinserido_em = case when v_reinsercao then pg_catalog.now() else reinserido_em end
    where id = v_part.id and execucao_integracao_id is not distinct from p_execucao_id
    returning id into v_participacao_id;
  else
    insert into public.participacoes_grupo(aluno_id, grupo_id, status, entrou_em, execucao_integracao_id)
    values(v_op.aluno_id, v_op.grupo_id, 'membro', pg_catalog.now(), p_execucao_id)
    returning id into v_participacao_id;
  end if;

  if v_op.tipo_concessao = 'reinsercao' then
    select * into v_periodo
    from public.periodos_acesso
    where id = v_op.periodo_origem_id and execucao_integracao_id is not distinct from p_execucao_id
      and aluno_id = v_op.aluno_id and grupo_id = v_op.grupo_id
    for update;
    if not found or not public.periodo_vigente_para_reinsercao(v_periodo,pg_catalog.clock_timestamp()) then
      raise exception 'Periodo original nao esta vigente; reinsercao bloqueada.';
    end if;
    v_periodo_id := v_periodo.id;
    v_inicio := v_periodo.inicio_em;
    v_fim := v_periodo.termina_em;
    v_status_periodo := v_periodo.status;

  elsif v_op.tipo_concessao = 'renovacao' then
    v_inicio := (v_plano->>'inicio')::timestamptz;
    v_fim := (v_plano->>'fim')::timestamptz;
    v_status_periodo := v_plano->>'status';
    v_periodo_id := (v_plano->>'periodo_id')::uuid;
    if v_periodo_id is null then
      insert into public.periodos_acesso(aluno_id,grupo_id,pagamento_id,inicio_em,termina_em,status,renovado_de,execucao_integracao_id)
      values(v_op.aluno_id,v_op.grupo_id,v_op.pagamento_id,v_inicio,v_fim,v_status_periodo,(v_plano->>'predecessor')::uuid,p_execucao_id)
      returning id into v_periodo_id;
    end if;

  elsif v_op.tipo_concessao = 'primeira_concessao' then
    select * into v_primeira from public.primeira_concessao_operacional(v_op);
    if not found then raise exception 'Primeira concessao inelegivel para confirmacao.'; end if;
    v_inicio := v_primeira.inicio_em;
    v_fuso := v_primeira.fuso_horario;
    v_duracao := v_primeira.duracao_dias;
    v_fim := ((v_inicio at time zone v_fuso) + pg_catalog.make_interval(days => v_duracao)) at time zone v_fuso;
    if v_fim <= v_inicio then raise exception 'Termino calculado invalido para primeira concessao.'; end if;
    if v_fim <= pg_catalog.now() then
      raise exception 'A validade calculada a partir do inicio oficial da turma ja expirou.';
    end if;
    v_status_periodo := case when v_inicio > pg_catalog.now() then 'agendado' else 'ativo' end;

    insert into public.periodos_acesso(
      aluno_id, matricula_id, grupo_id, pagamento_id, inicio_em, termina_em, status, execucao_integracao_id
    ) values (
      v_op.aluno_id, v_op.matricula_id, v_op.grupo_id, v_op.pagamento_id,
      v_inicio, v_fim, v_status_periodo, p_execucao_id
    )
    on conflict (pagamento_id, grupo_id)
      where pagamento_id is not null and grupo_id is not null
    do nothing
    returning id into v_periodo_id;

    if v_periodo_id is null then
      select pa.id, pa.inicio_em, pa.termina_em, pa.status
        into v_periodo_id, v_inicio, v_fim, v_status_periodo, p_execucao_id
      from public.periodos_acesso pa
      where pa.execucao_integracao_id is not distinct from p_execucao_id and pa.pagamento_id = v_op.pagamento_id and pa.grupo_id = v_op.grupo_id
      limit 1;
    end if;
  else
    raise exception 'Tipo de concessao desconhecido.';
  end if;

  v_historico := case
    when pg_catalog.jsonb_typeof(v_op.resultado->'confirmacoes') = 'array'
      then v_op.resultado->'confirmacoes' else '[]'::jsonb
  end;
  v_evento := pg_catalog.jsonb_build_object(
    'registrada_em', pg_catalog.now(),
    'id_externo', p_id_externo,
    'evidencia_whatsapp', p_resultado,
    'tipo_concessao', v_op.tipo_concessao,
    'participacao_id', v_participacao_id,
    'periodo_acesso_id', v_periodo_id,
    'inicio_em', v_inicio,
    'termina_em', v_fim,
    'status_periodo', v_status_periodo
  );
  if v_recibo_renovacao is not null then
    v_evento := v_evento || pg_catalog.jsonb_build_object('foi_reinsercao', v_reinsercao);
  end if;

  update public.operacoes_grupo_whatsapp
  set status = 'concluida',
      concluido_em = pg_catalog.now(),
      id_externo = p_id_externo,
      resultado = coalesce(v_op.resultado, '{}'::jsonb)
        || pg_catalog.jsonb_build_object(
          'confirmacoes', v_historico || pg_catalog.jsonb_build_array(v_evento)
        )
        || case when v_recibo_renovacao is not null
           then pg_catalog.jsonb_build_object('recibo_renovacao', v_recibo_renovacao)
           else '{}'::jsonb end,
      worker_id = null, lease_token = null, lease_expires_at = null,
      updated_at = pg_catalog.now(), ultimo_erro = null
  where id = v_op.id and execucao_integracao_id is not distinct from p_execucao_id;

  return query select v_op.id, v_participacao_id, v_periodo_id,
    v_inicio, v_fim, v_status_periodo, v_reinsercao;
end;
$function$;

CREATE OR REPLACE FUNCTION public.confirmar_inclusao_grupo_whatsapp(p_operacao_id uuid, p_worker_id uuid, p_lease_token uuid, p_id_externo text DEFAULT NULL::text, p_resultado jsonb DEFAULT '{}'::jsonb)
 RETURNS TABLE(operacao_id uuid, participacao_id uuid, periodo_acesso_id uuid, inicio_em timestamp with time zone, termina_em timestamp with time zone, status_periodo text, foi_reinsercao boolean)
 LANGUAGE sql SECURITY DEFINER SET search_path TO ''
AS $function$
  select * from integracao_privada.confirmar_inclusao_grupo_whatsapp(p_operacao_id,p_worker_id,p_lease_token,p_id_externo,p_resultado,null,null,false);
$function$;

CREATE FUNCTION public.confirmar_inclusao_integracao(p_execucao_id uuid, p_operacao_id uuid, p_worker_id uuid, p_lease_token uuid, p_id_externo text DEFAULT NULL::text, p_resultado jsonb DEFAULT '{}'::jsonb)
 RETURNS TABLE(operacao_id uuid, participacao_id uuid, periodo_acesso_id uuid, inicio_em timestamp with time zone, termina_em timestamp with time zone, status_periodo text, foi_reinsercao boolean)
 LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
begin
  perform integracao_privada.verificar_executor(p_execucao_id);
  return query select * from integracao_privada.confirmar_inclusao_grupo_whatsapp(p_operacao_id,p_worker_id,p_lease_token,p_id_externo,p_resultado,p_execucao_id,auth.uid(),false);
end;
$function$;

CREATE OR REPLACE FUNCTION integracao_privada.confirmar_criacao_grupo_whatsapp_multipla(p_operacao_id uuid, p_worker_id uuid, p_lease_token uuid, p_resultado jsonb, p_execucao_id uuid, p_identidade uuid)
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
    perform integracao_privada.verificar_executor(p_execucao_id);
    if p_worker_id is null or p_lease_token is null or op.ambiente_criacao is distinct from 'INTEGRACAO'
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

  if op.status <> 'grupo_criado' or op.worker_id is distinct from p_worker_id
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
      select r.lease_token into strict token
      from integracao_privada.reivindicar_inclusao_especifica(p_worker_id,inclusao,240,p_execucao_id,p_identidade) r;
      perform integracao_privada.confirmar_inclusao_grupo_whatsapp(inclusao,p_worker_id,token,null,
        '{"consulta_conclusiva":true,"consulta_whatsapp_confirmada":true,"membro_encontrado":true,"membro_ja_estava_no_grupo":true,"origem":"criacao_multipla"}'::jsonb || case when p_execucao_id is null then '{}'::jsonb else jsonb_build_object('execucao_id',p_execucao_id,'operacao_id',inclusao) end,p_execucao_id,p_identidade,true);
    end if;
  end loop;

  update public.operacoes_criacao_grupo_whatsapp
  set status = 'concluida', grupo_whatsapp_id = grupo, worker_id = null, lease_token = null,
    lease_expires_at = null, concluido_em = pg_catalog.now(), updated_at = pg_catalog.now(), ultimo_erro = null,
    resultado = op.resultado || pg_catalog.jsonb_build_object(
      'evidencias_criacao_multipla', historico,
      'confirmacao_multipla', recibo
    )
  where id = op.id and execucao_integracao_id is not distinct from p_execucao_id;
  return 'confirmado';
end $function$;

CREATE OR REPLACE FUNCTION public.confirmar_criacao_grupo_whatsapp_multipla(p_operacao_id uuid, p_worker_id uuid, p_lease_token uuid, p_resultado jsonb)
 RETURNS text
 LANGUAGE sql SECURITY DEFINER SET search_path TO ''
AS $function$
  select integracao_privada.confirmar_criacao_grupo_whatsapp_multipla(p_operacao_id,p_worker_id,p_lease_token,p_resultado,null,null);
$function$;

CREATE FUNCTION public.confirmar_criacao_multipla_integracao(p_execucao_id uuid, p_operacao_id uuid, p_worker_id uuid, p_lease_token uuid, p_resultado jsonb)
 RETURNS text
 LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
begin
  perform integracao_privada.verificar_executor(p_execucao_id);
  return integracao_privada.confirmar_criacao_grupo_whatsapp_multipla(p_operacao_id,p_worker_id,p_lease_token,p_resultado,p_execucao_id,auth.uid());
end;
$function$;

revoke all on function integracao_privada.confirmar_inclusao_grupo_whatsapp(uuid,uuid,uuid,text,jsonb,uuid,uuid,boolean),
  integracao_privada.confirmar_criacao_grupo_whatsapp_multipla(uuid,uuid,uuid,jsonb,uuid,uuid),
  public.confirmar_inclusao_integracao(uuid,uuid,uuid,uuid,text,jsonb),
  public.confirmar_criacao_multipla_integracao(uuid,uuid,uuid,uuid,jsonb)
  from public, anon, authenticated, service_role, magika_integracao;
grant execute on function public.confirmar_inclusao_integracao(uuid,uuid,uuid,uuid,text,jsonb),
  public.confirmar_criacao_multipla_integracao(uuid,uuid,uuid,uuid,jsonb) to magika_integracao;

commit;
