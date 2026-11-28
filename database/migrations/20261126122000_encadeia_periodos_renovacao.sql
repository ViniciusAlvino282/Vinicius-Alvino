begin;

-- Preserva a base da compra e encadeia a concessao sob o lock de aluno/grupo.
create or replace function public.confirmar_inclusao_grupo_whatsapp(
  p_operacao_id uuid,
  p_worker_id uuid,
  p_lease_token uuid,
  p_id_externo text default null::text,
  p_resultado jsonb default '{}'::jsonb
)
returns table(
  operacao_id uuid,
  participacao_id uuid,
  periodo_acesso_id uuid,
  inicio_em timestamptz,
  termina_em timestamptz,
  status_periodo text,
  foi_reinsercao boolean
)
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_op public.operacoes_grupo_whatsapp%rowtype;
  v_pg public.pagamentos%rowtype;
  v_m public.matriculas%rowtype;
  v_t public.turmas%rowtype;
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
begin
  select * into v_op
  from public.operacoes_grupo_whatsapp
  where id = p_operacao_id;
  if not found or v_op.acao <> 'adicionar' then
    raise exception 'Operacao de inclusao nao encontrada.';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(v_op.aluno_id::text || ':' || v_op.grupo_id::text, 0)
  );

  select * into v_op
  from public.operacoes_grupo_whatsapp
  where id = p_operacao_id
  for update;

  if v_op.tipo_concessao = 'renovacao' and p_worker_id is not null and p_lease_token is not null then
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
     or v_op.lease_expires_at <= pg_catalog.now()
     or (v_op.tipo_concessao = 'renovacao' and v_op.lease_expires_at <= pg_catalog.clock_timestamp()) then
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
  where g.id = v_op.grupo_id and g.ativo = true and g.autorizado = true
    and g.disponivel_no_whatsapp = true
    and g.modo_operacao = 'operacao_controlada'
    and right(g.whatsapp_group_id, 5) = '@g.us';
  if not found then
    raise exception 'Grupo inativo, nao autorizado ou indisponivel.';
  end if;

  select * into v_part
  from public.participacoes_grupo
  where aluno_id = v_op.aluno_id and grupo_id = v_op.grupo_id
  order by created_at desc, id desc
  limit 1
  for update;

  v_reinsercao := v_op.tipo_concessao = 'reinsercao'
    or (found and (v_part.status = 'removido' or v_part.saiu_em is not null));

  if found then
    update public.participacoes_grupo
    set status = 'membro',
        entrou_em = coalesce(entrou_em, pg_catalog.now()),
        saiu_em = null,
        reinserido_em = case when v_reinsercao then pg_catalog.now() else reinserido_em end
    where id = v_part.id
    returning id into v_participacao_id;
  else
    insert into public.participacoes_grupo(aluno_id, grupo_id, status, entrou_em)
    values(v_op.aluno_id, v_op.grupo_id, 'membro', pg_catalog.now())
    returning id into v_participacao_id;
  end if;

  if v_op.tipo_concessao = 'reinsercao' then
    select * into v_periodo
    from public.periodos_acesso
    where id = v_op.periodo_origem_id
      and aluno_id = v_op.aluno_id and grupo_id = v_op.grupo_id
    for update;
    if not found or v_periodo.status not in ('ativo','agendado')
       or v_periodo.termina_em <= pg_catalog.now() then
      raise exception 'Periodo original nao esta vigente; reinsercao bloqueada.';
    end if;
    v_periodo_id := v_periodo.id;
    v_inicio := v_periodo.inicio_em;
    v_fim := v_periodo.termina_em;
    v_status_periodo := v_periodo.status;

  elsif v_op.tipo_concessao = 'renovacao' then
    select * into v_pg
    from public.pagamentos
    where id = v_op.pagamento_id and aluno_id = v_op.aluno_id
      and status = 'aprovado' and matricula_id is null and grupo_id = v_op.grupo_id
    for update;
    if not found then raise exception 'Pagamento aprovado da renovacao nao encontrado.'; end if;

    select pa.* into v_periodo
    from public.periodos_acesso pa
    where pa.pagamento_id = v_op.pagamento_id and pa.grupo_id = v_op.grupo_id
    for update;

    if found then
      if v_periodo.aluno_id is distinct from v_op.aluno_id or not exists (
        select 1 from public.periodos_acesso predecessor
        where predecessor.id = v_periodo.renovado_de
          and predecessor.aluno_id = v_op.aluno_id and predecessor.grupo_id = v_op.grupo_id
      ) then
        raise exception 'Periodo existente nao corresponde a renovacao contratada.';
      end if;
      v_periodo_id := v_periodo.id;
      v_inicio := v_periodo.inicio_em;
      v_fim := v_periodo.termina_em;
      v_status_periodo := v_periodo.status;
    else
      select pr.duracao_dias into v_duracao
      from public.produtos pr
      where pr.id = v_pg.produto_id and pr.tipo = 'periodo_acesso';
      v_duracao := coalesce(nullif(v_pg.duracao_dias_contratada, 0), v_duracao);
      if v_duracao is null or v_duracao <= 0 then
        raise exception 'Duracao contratada da renovacao invalida.';
      end if;

      -- O periodo original permanece na operacao como prova da elegibilidade na compra.
      select pa.* into v_periodo
      from public.periodos_acesso pa
      where pa.id = v_op.periodo_base_id and pa.aluno_id = v_op.aluno_id
        and pa.grupo_id = v_op.grupo_id and pa.status in ('ativo','agendado')
        and pa.termina_em > pg_catalog.clock_timestamp()
      for update;
      if not found then raise exception 'Periodo-base da renovacao nao esta vigente.'; end if;
      v_inicio := v_periodo.termina_em;

      v_fuso := public.fuso_renovacao_grupo_whatsapp(v_op.grupo_id, v_pg.produto_id);
      if v_fuso is null then
        raise exception 'Renovacao sem vinculo operacional compativel e fuso horario inequivoco.';
      end if;

      -- O advisory lock por aluno/grupo ja foi adquirido acima. A ponta pode ter
      -- avancado enquanto este pagamento aguardava confirmacao de presenca.
      select pa.* into strict v_periodo
      from public.periodos_acesso pa
      where pa.aluno_id = v_op.aluno_id and pa.grupo_id = v_op.grupo_id
        and pa.status in ('ativo','agendado')
        and pa.termina_em >= v_inicio
      order by pa.termina_em desc, pa.created_at desc, pa.id desc
      limit 1
      for update;

      v_inicio := v_periodo.termina_em;
      v_fim := ((v_inicio at time zone v_fuso) + pg_catalog.make_interval(days => v_duracao)) at time zone v_fuso;
      if v_fim <= v_inicio then raise exception 'Termino calculado invalido para renovacao.'; end if;
      v_status_periodo := case when v_inicio > pg_catalog.clock_timestamp() then 'agendado' else 'ativo' end;

      insert into public.periodos_acesso(
        aluno_id, grupo_id, pagamento_id, inicio_em, termina_em, status, renovado_de
      ) values (
        v_op.aluno_id, v_op.grupo_id, v_op.pagamento_id,
        v_inicio, v_fim, v_status_periodo, v_periodo.id
      )
      returning id into v_periodo_id;
    end if;

  elsif v_op.tipo_concessao = 'primeira_concessao' then
    select * into v_pg
    from public.pagamentos
    where id = v_op.pagamento_id and aluno_id = v_op.aluno_id
      and matricula_id = v_op.matricula_id and status = 'aprovado'
    for update;
    if not found then raise exception 'Pagamento aprovado da primeira concessao nao encontrado.'; end if;

    select * into v_m
    from public.matriculas
    where id = v_op.matricula_id and aluno_id = v_op.aluno_id and status = 'ativa';
    if not found then raise exception 'Matricula ativa nao encontrada.'; end if;

    select * into v_t from public.turmas where id = v_m.turma_id;
    if not found or v_t.inicio_em is null then
      raise exception 'Turma sem inicio_em oficial; concessao bloqueada.';
    end if;
    v_fuso := v_t.fuso_horario;
    if not exists(select 1 from pg_catalog.pg_timezone_names z where z.name = v_fuso) then
      raise exception 'Fuso horario da turma invalido.';
    end if;

    select pr.duracao_dias into v_duracao
    from public.produtos pr where pr.id = v_m.produto_id;
    v_duracao := coalesce(nullif(v_pg.duracao_dias_contratada, 0), v_duracao);
    if v_duracao is null or v_duracao <= 0 then
      raise exception 'Duracao contratada da primeira concessao invalida.';
    end if;

    v_inicio := v_t.inicio_em;
    v_fim := ((v_inicio at time zone v_fuso) + pg_catalog.make_interval(days => v_duracao)) at time zone v_fuso;
    if v_fim <= v_inicio then raise exception 'Termino calculado invalido para primeira concessao.'; end if;
    if v_fim <= pg_catalog.now() then
      raise exception 'A validade calculada a partir do inicio oficial da turma ja expirou.';
    end if;
    v_status_periodo := case when v_inicio > pg_catalog.now() then 'agendado' else 'ativo' end;

    insert into public.periodos_acesso(
      aluno_id, matricula_id, grupo_id, pagamento_id, inicio_em, termina_em, status
    ) values (
      v_op.aluno_id, v_op.matricula_id, v_op.grupo_id, v_op.pagamento_id,
      v_inicio, v_fim, v_status_periodo
    )
    on conflict (pagamento_id, grupo_id)
      where pagamento_id is not null and grupo_id is not null
    do nothing
    returning id into v_periodo_id;

    if v_periodo_id is null then
      select pa.id, pa.inicio_em, pa.termina_em, pa.status
        into v_periodo_id, v_inicio, v_fim, v_status_periodo
      from public.periodos_acesso pa
      where pa.pagamento_id = v_op.pagamento_id and pa.grupo_id = v_op.grupo_id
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
  where id = v_op.id;

  return query select v_op.id, v_participacao_id, v_periodo_id,
    v_inicio, v_fim, v_status_periodo, v_reinsercao;
end;
$function$;

commit;
