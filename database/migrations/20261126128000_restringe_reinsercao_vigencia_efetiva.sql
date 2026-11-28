begin;

create function public.periodo_vigente_para_reinsercao(p public.periodos_acesso, instante timestamptz)
returns boolean language sql immutable set search_path = '' as $$
  select coalesce(p.status in ('ativo','agendado') and p.inicio_em <= instante and p.termina_em > instante,false)
$$;
revoke all on function public.periodo_vigente_para_reinsercao(public.periodos_acesso,timestamptz)
  from public,anon,authenticated,service_role;


create or replace function public.calcular_renovacao_whatsapp(p_operacao public.operacoes_grupo_whatsapp)
returns jsonb language plpgsql set search_path = '' as $$
declare
  pg public.pagamentos%rowtype;
  pa public.periodos_acesso%rowtype;
  predecessor uuid;
  inicio timestamptz;
  fim timestamptz;
  fuso text;
  dias integer;
begin
  select p.* into pg from public.pagamentos p join public.produtos pr on pr.id = p.produto_id
  where p.id = p_operacao.pagamento_id and p.aluno_id = p_operacao.aluno_id
    and p.grupo_id = p_operacao.grupo_id and p.matricula_id is null
    and p.status = 'aprovado' and pr.tipo = 'periodo_acesso';
  if not found then return '{"motivo":"pagamento_incompativel"}'; end if;

  select * into pa from public.periodos_acesso
  where pagamento_id = pg.id and grupo_id = pg.grupo_id;
  if found then
    if pa.aluno_id is distinct from pg.aluno_id
       or (pa.renovado_de is not null and not exists (
         select 1 from public.periodos_acesso anterior
         where anterior.id = pa.renovado_de and anterior.aluno_id = pg.aluno_id and anterior.grupo_id = pg.grupo_id
       ))
       or (pa.renovado_de is null and
           p_operacao.renovacao_referencia->>'modo' is distinct from 'sem_base') then
      return '{"motivo":"periodo_existente_incompativel"}';
    end if;
    if pa.status in ('ativo','agendado') and pa.inicio_em > pg_catalog.clock_timestamp()
       and not exists (select 1 from public.participacoes_grupo m
         where m.aluno_id=pg.aluno_id and m.grupo_id=pg.grupo_id and m.status='membro' and m.saiu_em is null) then
      return pg_catalog.jsonb_build_object('motivo','periodo_existente_aguardando_vigencia','inicio',pa.inicio_em);
    end if;
    if pa.status not in ('ativo','agendado') or pa.termina_em <= pg_catalog.clock_timestamp() then
      return '{"motivo":"pagamento_ja_concedido_sem_acesso_vigente"}';
    end if;
    return pg_catalog.jsonb_build_object('periodo_id',pa.id,'inicio',pa.inicio_em,'fim',pa.termina_em,'status',pa.status);
  end if;

  if p_operacao.renovacao_referencia is not null then
    if p_operacao.renovacao_referencia ? 'motivo' then return p_operacao.renovacao_referencia; end if;
    inicio := (p_operacao.renovacao_referencia->>'inicio')::timestamptz;
    fuso := p_operacao.renovacao_referencia->>'fuso';
    dias := (p_operacao.renovacao_referencia->>'dias')::integer;
  elsif p_operacao.periodo_base_id is not null then
    -- Operação anterior à migration: há prova explícita de uma base original.
    fuso := public.fuso_renovacao_grupo_whatsapp(pg.grupo_id,pg.produto_id);
    select coalesce(nullif(pg.duracao_dias_contratada,0), pr.duracao_dias)
      into dias from public.produtos pr where pr.id = pg.produto_id;
    select termina_em into inicio from public.periodos_acesso
    where id = p_operacao.periodo_base_id and aluno_id = pg.aluno_id and grupo_id = pg.grupo_id;
  else
    return '{"motivo":"historico_da_compra_incompleto"}';
  end if;
  if inicio is null or fuso is null or coalesce(dias,0) <= 0 then
    return '{"motivo":"referencia_contratual_incompleta"}';
  end if;

  if p_operacao.renovacao_referencia->>'modo' = 'sem_base' and exists (
    select 1 from public.periodos_acesso historico
    where historico.aluno_id = pg.aluno_id and historico.grupo_id = pg.grupo_id
      and historico.status in ('ativo','agendado','vencido')
      and historico.inicio_em <= inicio and historico.termina_em > inicio
      and historico.termina_em <= (p_operacao.renovacao_referencia->>'comprado_em')::timestamptz
  ) then return '{"motivo":"referencia_colide_com_historico"}'; end if;

  predecessor := p_operacao.periodo_base_id;
  if predecessor is not null and not exists (
    select 1 from public.periodos_acesso base
    where base.id = predecessor and base.aluno_id = pg.aluno_id and base.grupo_id = pg.grupo_id
      and base.status in ('ativo','agendado','vencido')
  ) then return '{"motivo":"base_original_incompativel"}'; end if;

  -- Só avança pela cobertura contínua. Histórico já expirado continua dando
  -- referência temporal; uma lacuna com colisão não define novo início.
  loop
    select * into pa from public.periodos_acesso
    where aluno_id = pg.aluno_id and grupo_id = pg.grupo_id
      and status in ('ativo','agendado','vencido')
      and inicio_em <= inicio and termina_em > inicio
    order by termina_em desc, created_at desc, id desc limit 1;
    exit when not found;
    inicio := pa.termina_em;
    predecessor := pa.id;
  end loop;
  fim := ((inicio at time zone fuso) + pg_catalog.make_interval(days=>dias)) at time zone fuso;
  if fim <= pg_catalog.clock_timestamp() then return '{"motivo":"validade_contratual_vencida"}'; end if;
  if exists (
    select 1 from public.periodos_acesso
    where aluno_id = pg.aluno_id and grupo_id = pg.grupo_id and status in ('ativo','agendado','vencido')
      and inicio_em > inicio and inicio_em < fim
  ) then return '{"motivo":"lacuna_com_periodo_futuro"}'; end if;
  return pg_catalog.jsonb_build_object('inicio',inicio,'fim',fim,'predecessor',predecessor,
    'status',case when inicio > pg_catalog.clock_timestamp() then 'agendado' else 'ativo' end);
end $$;

create or replace function public.bloquear_renovacao_whatsapp(p_operacao_id uuid,p_motivo text)
returns void language sql set search_path = '' as $$
  update public.operacoes_grupo_whatsapp op
  set status = case when p_motivo in ('validade_contratual_vencida','pagamento_ja_concedido_sem_acesso_vigente')
                 then 'cancelada' else 'pendente' end,
      agendada_para = case when p_motivo = 'periodo_existente_aguardando_vigencia' then
        coalesce((select p.inicio_em from public.periodos_acesso p
          where p.pagamento_id = op.pagamento_id and p.grupo_id = op.grupo_id and p.aluno_id = op.aluno_id),
          'infinity'::timestamptz)
        else 'infinity'::timestamptz end,
      ultimo_erro = p_motivo, worker_id = null, lease_token = null, lease_expires_at = null,
      resultado = coalesce(resultado,'{}'::jsonb) || pg_catalog.jsonb_build_object(
        'analise_administrativa',pg_catalog.jsonb_build_object('motivo',p_motivo,'registrado_em',pg_catalog.clock_timestamp())),
      updated_at = pg_catalog.clock_timestamp()
  where id = p_operacao_id and tipo_concessao = 'renovacao'
$$;

create or replace function public.inclusao_elegivel_para_mutacao(p_op public.operacoes_grupo_whatsapp)
returns boolean language sql set search_path = '' as $$
  select case p_op.tipo_concessao
    when 'primeira_concessao' then exists(select 1 from public.primeira_concessao_operacional(p_op))
    when 'renovacao' then not (public.calcular_renovacao_whatsapp(p_op) ? 'motivo')
      and not exists (select 1 from public.periodos_acesso p
        where p.pagamento_id=p_op.pagamento_id and p.aluno_id=p_op.aluno_id and p.grupo_id=p_op.grupo_id
          and not public.periodo_vigente_para_reinsercao(p,pg_catalog.clock_timestamp()))
    when 'reinsercao' then exists(select 1 from public.periodos_acesso p
      where p.id=p_op.periodo_origem_id and p.aluno_id=p_op.aluno_id and p.grupo_id=p_op.grupo_id
        and public.periodo_vigente_para_reinsercao(p,pg_catalog.clock_timestamp()))
    else false end
$$;

create or replace function public.reivindicar_inclusao_especifica_grupo_whatsapp(
  p_worker_id uuid,
  p_operacao_id uuid,
  p_lease_segundos integer default 240
)
returns table(
  operacao_id uuid,
  lease_token uuid,
  lease_expires_at timestamptz,
  pagamento_id uuid,
  matricula_id uuid,
  aluno_id uuid,
  aluno_telefone text,
  grupo_id uuid,
  grupo_jid text,
  comprado_em timestamptz,
  duracao_dias integer,
  turma_inicio_em timestamptz,
  fuso_horario text,
  tipo_concessao text,
  periodo_origem_id uuid,
  periodo_base_id uuid
)
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_aluno_id uuid;
  v_grupo_id uuid;
  v_op public.operacoes_grupo_whatsapp%rowtype;
  v_plano jsonb;
begin
  if p_worker_id is null or p_operacao_id is null then
    raise exception 'Worker e operacao sao obrigatorios.';
  end if;
  if p_lease_segundos is null or p_lease_segundos < 30 or p_lease_segundos > 900 then
    raise exception 'Lease deve estar entre 30 e 900 segundos.';
  end if;

  select o.aluno_id, o.grupo_id into v_aluno_id, v_grupo_id
  from public.operacoes_grupo_whatsapp o
  where o.id = p_operacao_id and o.acao = 'adicionar';

  if not found then
    raise exception 'Operacao de inclusao nao encontrada.';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(v_aluno_id::text || ':' || v_grupo_id::text, 0)
  );

  update public.operacoes_grupo_whatsapp o
  set status = 'indeterminada',
      ultimo_erro = 'Lease expirado; reconciliacao externa obrigatoria antes de nova tentativa.',
      worker_id = null, lease_token = null, lease_expires_at = null,
      updated_at = pg_catalog.now()
  where o.id = p_operacao_id and o.acao = 'adicionar'
    and o.status = 'processando'
    and (o.lease_expires_at is null or o.lease_expires_at <= pg_catalog.now());

  select * into v_op from public.operacoes_grupo_whatsapp o
  where o.id = p_operacao_id and o.tipo_concessao = 'renovacao'
    and o.status in ('pendente','falha') and o.agendada_para <= pg_catalog.now()
  for update;
  if found then
    v_plano := public.calcular_renovacao_whatsapp(v_op);
    if v_plano ? 'motivo' then
      perform public.bloquear_renovacao_whatsapp(v_op.id,v_plano->>'motivo');
      return;
    end if;
  end if;


  -- Per?odos de origem nunca s?o substitu?dos. Uma solicita??o futura
  -- conserva a fila e a elegibilidade volta a ser avaliada quando vencer a espera.
  update public.operacoes_grupo_whatsapp o
  set agendada_para = case when p.status in ('ativo','agendado') and p.inicio_em > clock_timestamp()
        and p.termina_em > p.inicio_em then p.inicio_em else o.agendada_para end,
      ultimo_erro = case when p.status in ('ativo','agendado') and p.inicio_em > clock_timestamp()
        and p.termina_em > p.inicio_em then 'periodo_origem_aguardando_vigencia'
        else 'periodo_origem_sem_vigencia' end
  from public.periodos_acesso p
  where o.id=p_operacao_id and o.tipo_concessao='reinsercao'
    and o.status in ('pendente','falha') and p.id=o.periodo_origem_id
    and p.aluno_id=o.aluno_id and p.grupo_id=o.grupo_id
    and not public.periodo_vigente_para_reinsercao(p,pg_catalog.clock_timestamp());

  return query
  with candidato as (
    select o.id
    from public.operacoes_grupo_whatsapp o
    join public.alunos a on a.id = o.aluno_id
      and public.pn_cadastrado_elegivel(a.telefone) is not null
    join public.grupos_whatsapp g on g.id = o.grupo_id
      and g.ativo = true and g.autorizado = true
      and g.disponivel_no_whatsapp = true
      and g.modo_operacao = 'operacao_controlada'
      and right(g.whatsapp_group_id, 5) = '@g.us'
    where o.id = p_operacao_id and o.acao = 'adicionar'
      and o.status in ('pendente','falha')
      and o.agendada_para <= pg_catalog.now()
      and (
        (o.tipo_concessao = 'primeira_concessao'
          and exists (select 1 from public.primeira_concessao_operacional(o)))
        or
        (o.tipo_concessao = 'renovacao' and v_plano is not null and not (v_plano ? 'motivo'))
        or
        (o.tipo_concessao = 'reinsercao'
          and o.pagamento_id is null and o.matricula_id is null
          and o.periodo_origem_id is not null
          and exists (
            select 1 from public.periodos_acesso pa
            where pa.id = o.periodo_origem_id and pa.aluno_id = o.aluno_id
              and pa.grupo_id = o.grupo_id
              and public.periodo_vigente_para_reinsercao(pa,pg_catalog.clock_timestamp())
          ))
      )
      and not exists (
        select 1
        from public.operacoes_grupo_whatsapp rem
        where rem.aluno_id = o.aluno_id
          and rem.grupo_id = o.grupo_id
          and rem.acao = 'remover'
          and rem.status in ('processando','indeterminada')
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
        iniciado_em = pg_catalog.now(), updated_at = pg_catalog.now(), ultimo_erro = null
    from candidato c where o.id = c.id
    returning o.*
  )
  select a.id, a.lease_token, a.lease_expires_at,
    a.pagamento_id, a.matricula_id, a.aluno_id, al.telefone,
    a.grupo_id, g.whatsapp_group_id, pg.comprado_em,
    coalesce(nullif(pg.duracao_dias_contratada,0), pr.duracao_dias),
    t.inicio_em, case when a.tipo_concessao = 'renovacao'
      then coalesce(a.renovacao_referencia->>'fuso',public.fuso_renovacao_grupo_whatsapp(a.grupo_id, pg.produto_id))
      else coalesce(t.fuso_horario, 'America/Recife') end,
    a.tipo_concessao, a.periodo_origem_id, a.periodo_base_id
  from atualizada a
  join public.alunos al on al.id = a.aluno_id
  join public.grupos_whatsapp g on g.id = a.grupo_id
  left join public.pagamentos pg on pg.id = a.pagamento_id
  left join public.matriculas m on m.id = a.matricula_id
  left join public.produtos pr on pr.id = coalesce(pg.produto_id, m.produto_id)
  left join public.turmas t on t.id = m.turma_id;
end;
$function$;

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

  if v_op.tipo_concessao in ('renovacao','reinsercao') and p_worker_id is not null and p_lease_token is not null then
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
     or (v_op.tipo_concessao in ('renovacao','reinsercao') and v_op.lease_expires_at <= pg_catalog.clock_timestamp()) then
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
      insert into public.periodos_acesso(aluno_id,grupo_id,pagamento_id,inicio_em,termina_em,status,renovado_de)
      values(v_op.aluno_id,v_op.grupo_id,v_op.pagamento_id,v_inicio,v_fim,v_status_periodo,(v_plano->>'predecessor')::uuid)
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

create or replace function public.solicitar_reinsercao_grupo_whatsapp(
  p_aluno_id uuid,
  p_grupo_id uuid,
  p_periodo_origem_id uuid,
  p_chave_idempotencia uuid
)
returns table(operacao_id uuid, status text, periodo_origem_id uuid)
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_op public.operacoes_grupo_whatsapp%rowtype;
  v_periodo public.periodos_acesso%rowtype;
  v_part public.participacoes_grupo%rowtype;
  v_grupo public.grupos_whatsapp%rowtype;
  v_nova_operacao_id uuid;
begin
  if p_aluno_id is null or p_grupo_id is null
     or p_periodo_origem_id is null or p_chave_idempotencia is null then
    raise exception 'Aluno, grupo, período original e chave são obrigatórios.';
  end if;

  -- Primeiro verifica a chave: uma repetição idêntica deve retornar a
  -- operação original mesmo que o período tenha vencido desde a solicitação.
  select op.* into v_op
  from public.operacoes_grupo_whatsapp op
  where op.chave_idempotencia = p_chave_idempotencia;

  if found then
    if v_op.acao <> 'adicionar'
       or v_op.tipo_concessao <> 'reinsercao'
       or v_op.aluno_id <> p_aluno_id
       or v_op.grupo_id <> p_grupo_id
       or v_op.periodo_origem_id <> p_periodo_origem_id
       or v_op.pagamento_id is not null
       or v_op.matricula_id is not null then
      raise exception 'Chave de idempotência já utilizada por outra solicitação.';
    end if;
    return query select v_op.id, v_op.status, v_op.periodo_origem_id;
    return;
  end if;

  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(p_aluno_id::text || ':' || p_grupo_id::text, 0)
  );

  -- Reconsulta depois do lock para cobrir chamadas concorrentes.
  select op.* into v_op
  from public.operacoes_grupo_whatsapp op
  where op.chave_idempotencia = p_chave_idempotencia
  for update;

  if found then
    if v_op.acao <> 'adicionar'
       or v_op.tipo_concessao <> 'reinsercao'
       or v_op.aluno_id <> p_aluno_id
       or v_op.grupo_id <> p_grupo_id
       or v_op.periodo_origem_id <> p_periodo_origem_id
       or v_op.pagamento_id is not null
       or v_op.matricula_id is not null then
      raise exception 'Chave de idempotência já utilizada por outra solicitação.';
    end if;
    return query select v_op.id, v_op.status, v_op.periodo_origem_id;
    return;
  end if;

  select pa.* into v_periodo
  from public.periodos_acesso pa
  where pa.id = p_periodo_origem_id
    and pa.aluno_id = p_aluno_id
    and pa.grupo_id = p_grupo_id
  for update;

  if not found then
    raise exception 'Período original não pertence ao aluno e grupo informados.';
  end if;

  if v_periodo.status not in ('ativo','agendado')
     or v_periodo.termina_em <= pg_catalog.clock_timestamp() then
    raise exception 'Período original sem validade vigente para uma nova reinserção.';
  end if;

  select g.* into v_grupo
  from public.grupos_whatsapp g
  where g.id = p_grupo_id
    and g.ativo = true
    and g.autorizado = true
    and g.disponivel_no_whatsapp = true
    and g.modo_operacao = 'operacao_controlada'
    and right(g.whatsapp_group_id, 5) = '@g.us';

  if not found then
    raise exception 'Grupo não autorizado ou indisponível para operação controlada.';
  end if;

  select pg.* into v_part
  from public.participacoes_grupo pg
  where pg.aluno_id = p_aluno_id
    and pg.grupo_id = p_grupo_id
  order by pg.created_at desc, pg.id desc
  limit 1
  for update;

  if not found or v_part.status not in ('removido','remocao_pendente') then
    raise exception 'Reinserção exige participação anterior removida ou em remoção pendente.';
  end if;

  if exists (
    select 1
    from public.operacoes_grupo_whatsapp op
    where op.aluno_id = p_aluno_id
      and op.grupo_id = p_grupo_id
      and op.acao = 'remover'
      and op.status in ('processando','indeterminada')
  ) then
    raise exception 'Existe remoção em processamento ou indeterminada; reconcilie antes da reinserção.';
  end if;


  select op.* into v_op from public.operacoes_grupo_whatsapp op
  where op.aluno_id=p_aluno_id and op.grupo_id=p_grupo_id and op.periodo_origem_id=p_periodo_origem_id
    and op.acao='adicionar' and op.tipo_concessao='reinsercao'
    and op.status in ('pendente','falha','processando','indeterminada')
  order by op.created_at,op.id limit 1 for update;
  if found then
    return query select v_op.id,v_op.status,v_op.periodo_origem_id;
    return;
  end if;

  insert into public.operacoes_grupo_whatsapp (
    pagamento_id, matricula_id, aluno_id, grupo_id, acao, status,
    tipo_concessao, periodo_origem_id, chave_idempotencia, agendada_para, ultimo_erro
  ) values (
    null, null, p_aluno_id, p_grupo_id, 'adicionar', 'pendente',
    'reinsercao', p_periodo_origem_id, p_chave_idempotencia, greatest(v_periodo.inicio_em,pg_catalog.now()),
    case when v_periodo.inicio_em > clock_timestamp() then 'periodo_origem_aguardando_vigencia' end
  )
  on conflict (chave_idempotencia) where chave_idempotencia is not null
  do nothing
  returning id into v_nova_operacao_id;

  if v_nova_operacao_id is null then
    select op.* into v_op
    from public.operacoes_grupo_whatsapp op
    where op.chave_idempotencia = p_chave_idempotencia
    for update;

    if not found
       or v_op.acao <> 'adicionar'
       or v_op.tipo_concessao <> 'reinsercao'
       or v_op.aluno_id <> p_aluno_id
       or v_op.grupo_id <> p_grupo_id
       or v_op.periodo_origem_id <> p_periodo_origem_id
       or v_op.pagamento_id is not null
       or v_op.matricula_id is not null then
      raise exception 'Conflito de idempotência para a chave informada.';
    end if;

    return query select v_op.id, v_op.status, v_op.periodo_origem_id;
    return;
  end if;

  -- Cancela somente remoções que ainda não iniciaram chamada externa.
  update public.operacoes_grupo_whatsapp op
  set status = 'cancelada',
      worker_id = null,
      lease_token = null,
      lease_expires_at = null,
      updated_at = pg_catalog.now(),
      ultimo_erro = 'Cancelada por solicitação de reinserção.'
  where op.aluno_id = p_aluno_id
    and op.grupo_id = p_grupo_id
    and op.acao = 'remover'
    and op.status in ('pendente','falha');

  return query
  select op.id, op.status, op.periodo_origem_id
  from public.operacoes_grupo_whatsapp op
  where op.id = v_nova_operacao_id;
end;
$function$;

create or replace function public.reconciliar_remocao_grupo_whatsapp(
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
        and p.termina_em>clock_timestamp()
      order by public.periodo_vigente_para_reinsercao(p,pg_catalog.clock_timestamp()) desc,
        case when p.inicio_em>clock_timestamp() then p.inicio_em end nulls first,p.termina_em desc,p.id limit 1;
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

create or replace function public.reconciliar_inclusao_grupo_whatsapp(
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

    if p_membro_encontrado and (
      op.tipo_concessao='reinsercao'
      or (op.tipo_concessao='renovacao' and exists(select 1 from public.periodos_acesso p
        where p.pagamento_id=op.pagamento_id and p.aluno_id=op.aluno_id and p.grupo_id=op.grupo_id))
    ) and not coalesce(public.inclusao_elegivel_para_mutacao(op),false) then
      update public.operacoes_grupo_whatsapp set resultado=coalesce(resultado,'{}') ||
        jsonb_build_object('efeito_externo_sem_vigencia',p_resultado_consulta),
        ultimo_erro='Inclusao externa comprovada sem vigencia; reconciliacao operacional necessaria.'
      where id=op.id;
      return 'indeterminada';
    end if;
    update public.operacoes_grupo_whatsapp set mutacao_reconciliada_em=clock_timestamp() where id=op.id;
  end if;
  return public.reconciliar_inclusao_grupo_whatsapp_legado(p_operacao_id,p_membro_encontrado,p_resultado_consulta,p_observacao);
end $$;

commit;
