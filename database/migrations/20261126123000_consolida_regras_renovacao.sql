begin;

alter table public.operacoes_grupo_whatsapp
  add column renovacao_referencia jsonb,
  drop constraint operacoes_grupo_whatsapp_periodo_base_tipo_check,
  add constraint operacoes_grupo_whatsapp_periodo_base_tipo_check check (
    (tipo_concessao = 'renovacao' or periodo_base_id is null)
    and (tipo_concessao = 'renovacao' or renovacao_referencia is null)
  );

-- Chamado com o lock transacional de aluno/grupo. Nunca grava uma concessão.
create function public.calcular_renovacao_whatsapp(p_operacao public.operacoes_grupo_whatsapp)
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
revoke all on function public.calcular_renovacao_whatsapp(public.operacoes_grupo_whatsapp) from public, anon, authenticated, service_role;

create function public.bloquear_renovacao_whatsapp(p_operacao_id uuid,p_motivo text)
returns void language sql set search_path = '' as $$
  update public.operacoes_grupo_whatsapp
  set status = case when p_motivo in ('validade_contratual_vencida','pagamento_ja_concedido_sem_acesso_vigente')
                 then 'cancelada' else 'pendente' end,
      agendada_para = 'infinity', ultimo_erro = p_motivo, worker_id = null, lease_token = null, lease_expires_at = null,
      resultado = coalesce(resultado,'{}'::jsonb) || pg_catalog.jsonb_build_object(
        'analise_administrativa',pg_catalog.jsonb_build_object('motivo',p_motivo,'registrado_em',pg_catalog.clock_timestamp())),
      updated_at = pg_catalog.clock_timestamp()
  where id = p_operacao_id and tipo_concessao = 'renovacao'
$$;
revoke all on function public.bloquear_renovacao_whatsapp(uuid,text) from public, anon, authenticated, service_role;

create function public.validar_renovacao_antes_mutacao_whatsapp(p_operacao_id uuid,p_worker_id uuid,p_lease_token uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  op public.operacoes_grupo_whatsapp%rowtype;
  plano jsonb;
begin
  select * into strict op from public.operacoes_grupo_whatsapp where id = p_operacao_id;
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(op.aluno_id::text || ':' || op.grupo_id::text,0));
  select * into strict op from public.operacoes_grupo_whatsapp where id = p_operacao_id for update;
  if op.acao <> 'adicionar' or op.tipo_concessao <> 'renovacao' or op.status <> 'processando'
     or p_worker_id is null or p_lease_token is null or op.worker_id is distinct from p_worker_id
     or op.lease_token is distinct from p_lease_token
     or op.lease_expires_at is null or op.lease_expires_at <= pg_catalog.clock_timestamp() then
    raise exception 'Lease invalido para validar renovacao.';
  end if;
  plano := public.calcular_renovacao_whatsapp(op);
  if plano ? 'motivo' then
    perform public.bloquear_renovacao_whatsapp(op.id,plano->>'motivo');
    return pg_catalog.jsonb_build_object('autorizada',false,'motivo',plano->>'motivo');
  end if;
  return pg_catalog.jsonb_build_object('autorizada',true,'valida_ate',plano->'fim');
end $$;
revoke all on function public.validar_renovacao_antes_mutacao_whatsapp(uuid,uuid,uuid) from public, anon, authenticated;
grant execute on function public.validar_renovacao_antes_mutacao_whatsapp(uuid,uuid,uuid) to service_role;

create or replace function public.ativar_matricula_apos_pagamento()
returns trigger
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_grupo record;
  v_duracao integer;
  v_status_matricula text;
  v_periodo public.periodos_acesso%rowtype;
  v_produto public.produtos%rowtype;
  v_referencia jsonb;
  v_config record;
  v_inicio timestamptz;
  v_local timestamp;
  v_variacao_fuso interval;
begin
  if new.status <> 'aprovado' then
    return new;
  end if;

  if tg_op = 'UPDATE'
     and old.status = 'aprovado'
     and old.matricula_id is not distinct from new.matricula_id then
    return new;
  end if;

  if new.matricula_id is not null then
    update public.matriculas
       set status = 'ativa'
     where id = new.matricula_id
       and aluno_id = new.aluno_id
       and status in ('solicitada', 'suspensa');

    select m.status into v_status_matricula
    from public.matriculas m
    where m.id = new.matricula_id
      and m.aluno_id = new.aluno_id;

    if not found then
      raise exception 'Matricula % nao encontrada para o pagamento %.', new.matricula_id, new.id;
    end if;

    if v_status_matricula <> 'ativa' then
      return new;
    end if;

    select coalesce(nullif(new.duracao_dias_contratada, 0), pr.duracao_dias)
      into v_duracao
    from public.matriculas m
    join public.produtos pr on pr.id = coalesce(m.produto_id, new.produto_id)
    where m.id = new.matricula_id and m.aluno_id = new.aluno_id;

    if v_duracao is null or v_duracao <= 0 then
      raise exception 'Duracao contratada invalida para a matricula %.', new.matricula_id;
    end if;

    if new.duracao_dias_contratada is distinct from v_duracao then
      update public.pagamentos
         set duracao_dias_contratada = v_duracao
       where id = new.id
         and duracao_dias_contratada is distinct from v_duracao;
    end if;

    for v_grupo in
      select g.id as grupo_id
      from public.matriculas m
      join public.turmas_grupos_whatsapp tg
        on tg.turma_id = m.turma_id and tg.ativo = true
      join public.grupos_whatsapp g
        on g.id = tg.grupo_whatsapp_id and g.ativo = true
      where m.id = new.matricula_id and m.aluno_id = new.aluno_id
    loop
      perform pg_catalog.pg_advisory_xact_lock(
        pg_catalog.hashtextextended(new.aluno_id::text || ':' || v_grupo.grupo_id::text, 0)
      );

      update public.operacoes_grupo_whatsapp
      set status = 'cancelada',
          worker_id = null, lease_token = null, lease_expires_at = null,
          updated_at = pg_catalog.now(),
          ultimo_erro = 'Cancelada por nova concessao de acesso.'
      where aluno_id = new.aluno_id and grupo_id = v_grupo.grupo_id
        and acao = 'remover' and status in ('pendente','falha');

      insert into public.participacoes_grupo(aluno_id, grupo_id, status)
      select new.aluno_id, v_grupo.grupo_id, 'pendente'
      where not exists (
        select 1 from public.participacoes_grupo p
        where p.aluno_id = new.aluno_id and p.grupo_id = v_grupo.grupo_id
      );

      insert into public.operacoes_grupo_whatsapp(
        pagamento_id, matricula_id, aluno_id, grupo_id, acao, status, tipo_concessao
      )
      select new.id, new.matricula_id, new.aluno_id, v_grupo.grupo_id,
             'adicionar', 'pendente', 'primeira_concessao'
      where exists (
        select 1 from public.grupos_whatsapp g
        where g.id = v_grupo.grupo_id and g.ativo = true and g.autorizado = true
          and g.disponivel_no_whatsapp = true
          and g.modo_operacao = 'operacao_controlada'
          and right(g.whatsapp_group_id, 5) = '@g.us'
      )
      on conflict (pagamento_id, grupo_id, acao) do nothing;
    end loop;

    return new;
  end if;

  if new.grupo_id is null then return new; end if;
  select * into v_produto from public.produtos
  where id = new.produto_id and tipo = 'periodo_acesso';
  if not found then return new; end if;

  select count(*) as vinculos, min(t.inicio_em) as inicio, min(t.fuso_horario) as fuso
    into v_config
  from public.turmas_grupos_whatsapp tg
  join public.turmas t on t.id = tg.turma_id
  where tg.ativo and tg.grupo_whatsapp_id = new.grupo_id
    and (v_produto.turma_id is null or v_produto.turma_id = t.id)
    and (v_produto.curso_id is null or v_produto.curso_id = t.curso_id);
  if v_config.vinculos = 0 then return new; end if;

  v_duracao := coalesce(
    nullif(new.duracao_dias_contratada, 0),
    v_produto.duracao_dias
  );

  if v_duracao is null or v_duracao <= 0 then
    raise exception 'Duracao contratada invalida para renovacao do pagamento %.', new.id;
  end if;

  if new.duracao_dias_contratada is distinct from v_duracao then
    update public.pagamentos
       set duracao_dias_contratada = v_duracao
     where id = new.id
       and duracao_dias_contratada is distinct from v_duracao;
  end if;

  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(new.aluno_id::text || ':' || new.grupo_id::text, 0)
  );

  select pa.* into v_periodo from public.periodos_acesso pa
  where pa.aluno_id = new.aluno_id and pa.grupo_id = new.grupo_id
    and pa.status in ('ativo','agendado','vencido')
    and pa.created_at <= new.comprado_em
    and pa.inicio_em <= new.comprado_em and pa.termina_em > new.comprado_em
  order by pa.termina_em desc,pa.created_at desc,pa.id desc limit 1
  for update;

  if v_config.vinculos <> 1 or not exists (
    select 1 from pg_catalog.pg_timezone_names where name = v_config.fuso
  ) or (v_periodo.id is null and v_config.inicio is null) then
    v_referencia := '{"motivo":"configuracao_oficial_ausente_ou_ambigua"}';
  elsif exists (
    select 1 from public.periodos_acesso pa
    where pa.aluno_id = new.aluno_id and pa.grupo_id = new.grupo_id
      and pa.status = 'cancelado' and pa.created_at <= new.comprado_em
      and pa.inicio_em <= new.comprado_em and pa.termina_em > new.comprado_em
  ) then
    v_referencia := '{"motivo":"historico_da_compra_incompleto"}';
  else
    if v_periodo.id is not null then
      v_inicio := v_periodo.termina_em;
    else
      v_local := (new.comprado_em at time zone v_config.fuso)::date
               + (v_config.inicio at time zone v_config.fuso)::time;
      v_inicio := v_local at time zone v_config.fuso;
    end if;
    v_referencia := pg_catalog.jsonb_build_object(
      'modo',case when v_periodo.id is null then 'sem_base' else 'com_base' end,
      'inicio',v_inicio,'fuso',v_config.fuso,'dias',v_duracao
    );
    if v_periodo.id is null then
      if (v_inicio at time zone v_config.fuso) is distinct from v_local then
        v_referencia := v_referencia || '{"motivo":"horario_local_inexistente"}'::jsonb;
      else
        -- Detecta offset duplicado na transi??o local, inclusive de meia hora.
        v_variacao_fuso :=
          ((v_inicio + interval '24 hours') at time zone v_config.fuso)
          - ((v_inicio - interval '24 hours') at time zone v_config.fuso)
          - interval '48 hours';
        if v_variacao_fuso <> interval '0'
           and (((v_inicio + v_variacao_fuso) at time zone v_config.fuso) = v_local
             or ((v_inicio - v_variacao_fuso) at time zone v_config.fuso) = v_local) then
          v_referencia := v_referencia || '{"motivo":"horario_local_ambiguo"}'::jsonb;
        end if;
      end if;
    end if;
  end if;
  v_referencia := v_referencia || pg_catalog.jsonb_build_object('comprado_em',new.comprado_em);
  insert into public.operacoes_grupo_whatsapp(
    pagamento_id, aluno_id, grupo_id, acao, status, tipo_concessao, periodo_base_id,
    renovacao_referencia, agendada_para, ultimo_erro, resultado
  )
  select new.id, new.aluno_id, new.grupo_id, 'adicionar','pendente','renovacao',v_periodo.id,
    v_referencia,case when v_referencia ? 'motivo' then 'infinity'::timestamptz else pg_catalog.now() end,
    v_referencia->>'motivo',case when v_referencia ? 'motivo' then pg_catalog.jsonb_build_object(
      'analise_administrativa',pg_catalog.jsonb_build_object('motivo',v_referencia->>'motivo','registrado_em',pg_catalog.clock_timestamp()))
      else '{}'::jsonb end
  from public.grupos_whatsapp g
  where g.id = new.grupo_id and g.ativo and g.autorizado and g.disponivel_no_whatsapp
    and g.modo_operacao = 'operacao_controlada' and pg_catalog.right(g.whatsapp_group_id,5) = '@g.us'
  on conflict (pagamento_id,grupo_id,acao) do nothing;

  return new;
end;
$function$;

create or replace function public.registrar_renovacao_acesso(
  p_aluno_id uuid,
  p_grupo_id uuid,
  p_produto_id uuid,
  p_provedor text,
  p_referencia_externa text,
  p_status_pagamento text default 'aprovado'::text
)
returns table(
  pagamento_id uuid,
  periodo_acesso_id uuid,
  inicio_em timestamptz,
  termina_em timestamptz,
  status_periodo text,
  status_participacao text
)
language plpgsql
set search_path to ''
as $function$
declare
  v_produto public.produtos%rowtype;
  v_grupo public.grupos_whatsapp%rowtype;
  v_pagamento public.pagamentos%rowtype;
  v_operacao public.operacoes_grupo_whatsapp%rowtype;
  v_pagamento_id uuid;
  v_status_participacao text;
begin
  if p_aluno_id is null or p_grupo_id is null or p_produto_id is null then
    raise exception 'Aluno, grupo e produto são obrigatórios.';
  end if;

  if p_status_pagamento is distinct from 'aprovado' then
    raise exception 'Esta RPC registra somente renovações com pagamento aprovado.';
  end if;

  if p_provedor is null
     or p_provedor not in ('manual', 'mercado_pago', 'hotmart', 'outro') then
    raise exception 'Provedor de pagamento inválido.';
  end if;

  if nullif(pg_catalog.btrim(p_referencia_externa), '') is null then
    raise exception 'A referência externa é obrigatória para garantir idempotência.';
  end if;

  -- Serializa renovações do mesmo aluno e grupo.
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(p_aluno_id::text || ':' || p_grupo_id::text, 0)
  );

  if not exists (
    select 1 from public.alunos a where a.id = p_aluno_id
  ) then
    raise exception 'Aluno não encontrado.';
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

  select pr.* into v_produto
  from public.produtos pr
  where pr.id = p_produto_id
    and pr.tipo = 'periodo_acesso'
    and pr.ativo = true;

  if not found
     or v_produto.duracao_dias is null
     or v_produto.duracao_dias <= 0 then
    raise exception 'Produto de período de acesso inválido, inativo ou sem duração.';
  end if;

  -- turmas_grupos_whatsapp é a relação canônica. grupos_whatsapp.turma_id
  -- permanece apenas por compatibilidade e pode ser NULL em grupos criados
  -- automaticamente ou compartilhados entre turmas.
  if (v_produto.turma_id is not null or v_produto.curso_id is not null)
     and not exists (
       select 1
       from public.turmas_grupos_whatsapp tg
       join public.turmas t on t.id = tg.turma_id
       where tg.grupo_whatsapp_id = p_grupo_id
         and tg.ativo = true
         and (v_produto.turma_id is null or tg.turma_id = v_produto.turma_id)
         and (v_produto.curso_id is null or t.curso_id = v_produto.curso_id)
     ) then
    raise exception 'O produto não corresponde a uma turma ativa vinculada ao grupo informado.';
  end if;

  -- Se a referência já foi processada para este grupo, retorna a operação
  -- existente sem recalcular o período-base após uma renovação concluída.
  select pg.* into v_pagamento
  from public.pagamentos pg
  where pg.provedor = p_provedor
    and pg.referencia_externa = pg_catalog.btrim(p_referencia_externa)
  for update;

  if found then
    if v_pagamento.aluno_id is distinct from p_aluno_id
       or v_pagamento.produto_id is distinct from p_produto_id
       or v_pagamento.matricula_id is not null
       or v_pagamento.status is distinct from 'aprovado'
       or (v_pagamento.grupo_id is not null and v_pagamento.grupo_id is distinct from p_grupo_id) then
      raise exception 'A referência externa já foi utilizada por outro pagamento ou contexto.';
    end if;

    if v_pagamento.grupo_id is null then
      raise exception 'Pagamento legado sem grupo contratado; analise administrativa necessaria.';
    end if;

    v_pagamento_id := v_pagamento.id;

    select op.* into v_operacao
    from public.operacoes_grupo_whatsapp op
    where op.pagamento_id = v_pagamento_id
      and op.grupo_id = p_grupo_id
      and op.acao = 'adicionar'
    for update;

    if found then
      if v_operacao.tipo_concessao is distinct from 'renovacao'
         or v_operacao.matricula_id is not null
         or (v_operacao.periodo_base_id is null and v_operacao.renovacao_referencia is null) then
        raise exception 'A operação existente não corresponde a uma renovação.';
      end if;

      select part.status into v_status_participacao
      from public.participacoes_grupo part
      where part.aluno_id = p_aluno_id
        and part.grupo_id = p_grupo_id;

      return query
      select v_pagamento_id, null::uuid, null::timestamptz,
             null::timestamptz, null::text, v_status_participacao;
      return;
    end if;
  end if;

  -- A chave externa é única no banco. Em repetição idêntica, reutiliza o pagamento.
  insert into public.pagamentos (
    aluno_id, produto_id, matricula_id, grupo_id, valor, moeda,
    status, provedor, referencia_externa, pago_em, duracao_dias_contratada
  )
  values (
    p_aluno_id, p_produto_id, null, p_grupo_id, v_produto.preco, 'BRL',
    'aprovado', p_provedor, pg_catalog.btrim(p_referencia_externa),
    pg_catalog.now(), v_produto.duracao_dias
  )
  on conflict (provedor, referencia_externa)
    where referencia_externa is not null
  do nothing
  returning id into v_pagamento_id;

  if v_pagamento_id is null then
    select pg.* into v_pagamento
    from public.pagamentos pg
    where pg.provedor = p_provedor
      and pg.referencia_externa = pg_catalog.btrim(p_referencia_externa)
    for update;

    if not found
       or v_pagamento.aluno_id is distinct from p_aluno_id
       or v_pagamento.produto_id is distinct from p_produto_id
       or v_pagamento.matricula_id is not null
       or v_pagamento.status is distinct from 'aprovado'
       or (v_pagamento.grupo_id is not null and v_pagamento.grupo_id is distinct from p_grupo_id) then
      raise exception 'A referência externa já foi utilizada por outro pagamento ou contexto.';
    end if;

    if v_pagamento.grupo_id is null then
      raise exception 'Pagamento legado sem grupo contratado; analise administrativa necessaria.';
    end if;

    v_pagamento_id := v_pagamento.id;
  end if;

  select op.* into v_operacao
  from public.operacoes_grupo_whatsapp op
  where op.pagamento_id = v_pagamento_id
    and op.grupo_id = p_grupo_id
    and op.acao = 'adicionar'
  for update;

  if not found
     or v_operacao.tipo_concessao is distinct from 'renovacao'
     or v_operacao.matricula_id is not null
     or (v_operacao.periodo_base_id is null and v_operacao.renovacao_referencia is null) then
    raise exception 'A operação de renovação não corresponde ao período-base vigente.';
  end if;

  select part.status into v_status_participacao
  from public.participacoes_grupo part
  where part.aluno_id = p_aluno_id
    and part.grupo_id = p_grupo_id;

  -- Não cria período antecipadamente. Os campos de período permanecem NULL
  -- até a confirmação transacional da inclusão no WhatsApp.
  return query
  select v_pagamento_id, null::uuid, null::timestamptz,
         null::timestamptz, null::text, v_status_participacao;
end;
$function$;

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

  return query
  with candidato as (
    select o.id
    from public.operacoes_grupo_whatsapp o
    join public.alunos a on a.id = o.aluno_id
      and nullif(pg_catalog.btrim(a.telefone), '') is not null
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
          and o.pagamento_id is not null and o.matricula_id is not null
          and exists (
            select 1 from public.pagamentos pg
            join public.matriculas m on m.id = o.matricula_id
            join public.turmas t on t.id = m.turma_id
            join pg_catalog.pg_timezone_names tz on tz.name = t.fuso_horario
            join public.turmas_grupos_whatsapp tg on tg.turma_id = m.turma_id
              and tg.grupo_whatsapp_id = o.grupo_id and tg.ativo = true
            where pg.id = o.pagamento_id and pg.aluno_id = o.aluno_id
              and pg.matricula_id = o.matricula_id and pg.status = 'aprovado'
              and coalesce(pg.duracao_dias_contratada, 0) > 0
              and m.aluno_id = o.aluno_id and m.status = 'ativa'
              and t.inicio_em is not null
              and (
                ((t.inicio_em at time zone t.fuso_horario)
                  + pg_catalog.make_interval(days => pg.duracao_dias_contratada))
                at time zone t.fuso_horario
              ) > pg_catalog.now()
          ))
        or
        (o.tipo_concessao = 'renovacao' and v_plano is not null and not (v_plano ? 'motivo'))
        or
        (o.tipo_concessao = 'reinsercao'
          and o.pagamento_id is null and o.matricula_id is null
          and o.periodo_origem_id is not null
          and exists (
            select 1 from public.periodos_acesso pa
            where pa.id = o.periodo_origem_id and pa.aluno_id = o.aluno_id
              and pa.grupo_id = o.grupo_id and pa.status in ('ativo','agendado')
              and pa.termina_em > pg_catalog.now()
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
    coalesce(pg.duracao_dias_contratada, pr.duracao_dias),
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
    v_plano := public.calcular_renovacao_whatsapp(v_op);
    if v_plano ? 'motivo' then
      raise exception 'Renovacao bloqueada: %.',v_plano->>'motivo';
    end if;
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
