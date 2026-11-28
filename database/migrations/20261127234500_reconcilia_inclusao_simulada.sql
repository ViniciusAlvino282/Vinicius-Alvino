begin;

CREATE OR REPLACE FUNCTION integracao_privada.confirmar_inclusao_grupo_whatsapp(p_operacao_id uuid, p_worker_id uuid, p_lease_token uuid, p_id_externo text, p_resultado jsonb, p_execucao_id uuid, p_identidade uuid, p_presenca_criacao boolean, p_administrador uuid)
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
    if p_administrador is null then
      perform integracao_privada.verificar_executor(p_execucao_id);
    end if;
    if (p_administrador is null and (p_worker_id is null or p_lease_token is null))
      or p_resultado->>'execucao_id' is distinct from p_execucao_id::text
      or p_resultado->>'operacao_id' is distinct from v_op.id::text
      or (p_administrador is null and not p_presenca_criacao and (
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

  if p_administrador is not null then
    if p_execucao_id is null or (not p_presenca_criacao and v_op.status <> 'indeterminada')
      or (p_presenca_criacao and v_op.status <> 'pendente') then
      raise exception 'Estado administrativo da inclusão incompatível.';
    end if;
  elsif v_op.status <> 'processando'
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

revoke all on function integracao_privada.confirmar_inclusao_grupo_whatsapp(uuid,uuid,uuid,text,jsonb,uuid,uuid,boolean,uuid)
  from public, anon, authenticated, service_role, magika_integracao, magika_simulador, magika_integracao_api;

CREATE OR REPLACE FUNCTION integracao_privada.confirmar_inclusao_grupo_whatsapp(p_operacao_id uuid, p_worker_id uuid, p_lease_token uuid, p_id_externo text, p_resultado jsonb, p_execucao_id uuid, p_identidade uuid, p_presenca_criacao boolean)
 RETURNS TABLE(operacao_id uuid, participacao_id uuid, periodo_acesso_id uuid, inicio_em timestamp with time zone, termina_em timestamp with time zone, status_periodo text, foi_reinsercao boolean)
 LANGUAGE sql SECURITY DEFINER SET search_path = '' AS $$
  select * from integracao_privada.confirmar_inclusao_grupo_whatsapp(
    p_operacao_id,p_worker_id,p_lease_token,p_id_externo,p_resultado,p_execucao_id,p_identidade,p_presenca_criacao,null);
$$;

create function public.reconciliar_inclusao_integracao(p_execucao_id uuid,p_operacao_id uuid,p_observacao_id uuid)
returns text language plpgsql security definer set search_path = '' as $$
declare
  ator uuid := integracao_privada.identidade('administrador');
  op public.operacoes_grupo_whatsapp%rowtype;
  efeito integracao_privada.efeitos_mudanca_simulada%rowtype;
  observacao integracao_privada.observacoes_simuladas%rowtype;
  jid text;
begin
  perform 1 from integracao_privada.execucoes where id=p_execucao_id
    and criada_por=ator and status in ('ativa','encerrando') for share;
  if not found then raise exception using errcode='42501',message='Execução indisponível.'; end if;
  select * into op from public.operacoes_grupo_whatsapp
    where id=p_operacao_id and execucao_integracao_id=p_execucao_id and acao='adicionar';
  if not found then return 'prova_indisponivel'; end if;
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(op.aluno_id::text||':'||op.grupo_id::text,0));
  select * into op from public.operacoes_grupo_whatsapp
    where id=p_operacao_id and execucao_integracao_id=p_execucao_id and acao='adicionar' for update;
  if not found then return 'prova_indisponivel'; end if;
  if op.mutacao_reconciliada_em is not null then
    return case when op.resultado->'reconciliacao_mutacao'->>'observacao_id'=p_observacao_id::text
      then op.status else 'prova_indisponivel' end;
  end if;
  if op.status<>'indeterminada' or op.mutacao_inicio_em is null then return 'operacao_nao_reconciliavel'; end if;

  select e.* into efeito from integracao_privada.efeitos_mudanca_simulada e
    join integracao_privada.efeitos_criacao_simulada c on c.id=e.grupo_evento_id and c.execucao_id=e.execucao_id
    join public.grupos_whatsapp g on g.id=op.grupo_id and g.execucao_integracao_id=e.execucao_id and g.whatsapp_group_id=c.jid
    where e.operacao_id=op.id and e.execucao_id=p_execucao_id and e.acao=op.acao
      and e.aluno_id=op.aluno_id and e.pn=op.mutacao_pn and e.marcador_em=op.mutacao_inicio_em
      and e.executor_id=op.executor_integracao_lease_id;
  if not found then return 'indeterminada'; end if;
  perform 1 from integracao_privada.grupos_simulados where evento_id=efeito.grupo_evento_id for update;
  if not found then return 'indeterminada'; end if;
  select * into observacao from integracao_privada.observacoes_simuladas where id=p_observacao_id
    and efeito_id=efeito.id and observado_em>=greatest(efeito.efetuado_em,op.mutacao_retorno_em);
  if not found or observacao.presenca<>'presente'
    or exists(select 1 from integracao_privada.observacoes_simuladas o
      where o.efeito_id=efeito.id and o.observado_em>observacao.observado_em)
    or exists(select 1 from integracao_privada.efeitos_mudanca_simulada e
      where e.grupo_evento_id=efeito.grupo_evento_id and e.pn=efeito.pn and e.id<>efeito.id
        and e.efetuado_em>=efeito.efetuado_em)
    or not exists(select 1 from integracao_privada.participantes_simulados p
      where p.evento_id=efeito.grupo_evento_id and p.pn=efeito.pn and not p.administrador)
    or not coalesce(public.inclusao_elegivel_para_mutacao(op),false) then return 'indeterminada'; end if;

  update public.operacoes_grupo_whatsapp set mutacao_reconciliada_em=clock_timestamp(),
    resultado=resultado || jsonb_build_object('reconciliacao_mutacao',jsonb_build_object(
      'administrador_id',ator,'executor_original_id',efeito.executor_id,'evento_id',efeito.id,
      'observacao_id',observacao.id,'observado_em',observacao.observado_em,'presenca',observacao.presenca))
    where id=op.id and execucao_integracao_id=p_execucao_id;
  select c.jid into strict jid from integracao_privada.efeitos_criacao_simulada c where c.id=efeito.grupo_evento_id;
  perform integracao_privada.confirmar_inclusao_grupo_whatsapp(op.id,null,null,null,
    jsonb_build_object('execucao_id',p_execucao_id,'operacao_id',op.id,'grupo_jid',jid,
      'participante_jid',efeito.pn,'consulta_whatsapp_confirmada',true,'membro_encontrado',true,
      'consulta_posterior_confirmada',true,'observacao_id',observacao.id),
    p_execucao_id,efeito.executor_id,false,ator);
  return 'concluida';
end;
$$;
revoke all on function public.reconciliar_inclusao_integracao(uuid,uuid,uuid)
  from public, anon, authenticated, service_role, magika_simulador, magika_integracao_api;
grant execute on function public.reconciliar_inclusao_integracao(uuid,uuid,uuid) to magika_integracao;

commit;
