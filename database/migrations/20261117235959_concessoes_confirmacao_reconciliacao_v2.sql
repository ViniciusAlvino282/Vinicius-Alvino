-- Consolidação final do contrato de concessões e reconciliação de inclusão.
-- Depende das migrations de concessão integrada e criação de grupo por turma.
-- Validar a sequência completa em PostgreSQL de homologação antes da aplicação.
-- Não executar automaticamente.

begin;


-- Renovacoes registradas pela RPC passam a carregar o grupo de destino.
-- Pagamentos antigos permanecem com grupo_id NULL e mantêm o filtro por produto.
alter table public.pagamentos
  add column if not exists grupo_id uuid;

do $$
begin
  if not exists (
    select 1 from pg_constraint
    where conrelid = 'public.pagamentos'::regclass
      and conname = 'pagamentos_grupo_id_fkey'
  ) then
    alter table public.pagamentos
      add constraint pagamentos_grupo_id_fkey
      foreign key (grupo_id) references public.grupos_whatsapp(id)
      on delete restrict;
  end if;
end;
$$;

create index if not exists pagamentos_grupo_id_idx
  on public.pagamentos(grupo_id)
  where grupo_id is not null;


-- Renovação: registra o pagamento e a operação; o período só nasce
-- quando confirmar_inclusao_grupo_whatsapp comprovar a presença no grupo.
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
  v_periodo_base public.periodos_acesso%rowtype;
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
      if exists (
        select 1 from public.operacoes_grupo_whatsapp op
        where op.pagamento_id = v_pagamento.id
          and op.grupo_id <> p_grupo_id
      ) then
        raise exception 'Pagamento antigo já possui operações em outro grupo; reconciliação manual necessária.';
      end if;

      update public.pagamentos
      set grupo_id = p_grupo_id
      where id = v_pagamento.id and grupo_id is null;

      v_pagamento.grupo_id := p_grupo_id;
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
         or v_operacao.periodo_base_id is null then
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

  select pa.* into v_periodo_base
  from public.periodos_acesso pa
  where pa.aluno_id = p_aluno_id
    and pa.grupo_id = p_grupo_id
    and pa.status in ('ativo', 'agendado')
    and pa.termina_em > pg_catalog.now()
  order by pa.termina_em desc, pa.created_at desc, pa.id desc
  limit 1
  for update;

  if not found then
    raise exception 'Não existe período vigente para renovar neste aluno e grupo.';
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
      if exists (
        select 1 from public.operacoes_grupo_whatsapp op
        where op.pagamento_id = v_pagamento.id
          and op.grupo_id <> p_grupo_id
      ) then
        raise exception 'Pagamento antigo já possui operações em outro grupo; reconciliação manual necessária.';
      end if;

      update public.pagamentos
      set grupo_id = p_grupo_id
      where id = v_pagamento.id and grupo_id is null;
    end if;

    v_pagamento_id := v_pagamento.id;
  end if;

  -- O Trigger de pagamento normalmente cria a operação. Este INSERT é
  -- um fallback idempotente para pagamentos existentes sem operação do grupo.
  insert into public.operacoes_grupo_whatsapp (
    pagamento_id, matricula_id, aluno_id, grupo_id, acao, status,
    tipo_concessao, periodo_base_id
  )
  values (
    v_pagamento_id, null, p_aluno_id, p_grupo_id, 'adicionar', 'pendente',
    'renovacao', v_periodo_base.id
  )
  on conflict on constraint operacoes_grupo_whatsapp_pagamento_grupo_acao_key do nothing;

  select op.* into v_operacao
  from public.operacoes_grupo_whatsapp op
  where op.pagamento_id = v_pagamento_id
    and op.grupo_id = p_grupo_id
    and op.acao = 'adicionar'
  for update;

  if not found
     or v_operacao.tipo_concessao is distinct from 'renovacao'
     or v_operacao.matricula_id is not null
     or v_operacao.periodo_base_id is distinct from v_periodo_base.id then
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


-- Limita a renovação ao grupo persistido no pagamento quando informado.
CREATE OR REPLACE FUNCTION public.ativar_matricula_apos_pagamento()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_grupo record;
  v_duracao integer;
  v_status_matricula text;
  v_periodo public.periodos_acesso%rowtype;
  v_produto public.produtos%rowtype;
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

  -- Pagamento sem matricula e valido como renovacao somente para produto periodo_acesso.
  select pr.* into v_produto
  from public.produtos pr
  where pr.id = new.produto_id and pr.tipo = 'periodo_acesso';

  if not found then
    return new;
  end if;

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

  for v_periodo in
    select pa.*
    from public.periodos_acesso pa
    where pa.aluno_id = new.aluno_id
      and pa.status in ('ativo','agendado')
      and pa.termina_em > pg_catalog.now()
      and (new.grupo_id is null or pa.grupo_id = new.grupo_id)
      and (
        (v_produto.turma_id is null and v_produto.curso_id is null)
        or exists (
          select 1
          from public.turmas_grupos_whatsapp tg
          join public.turmas t on t.id = tg.turma_id
          where tg.grupo_whatsapp_id = pa.grupo_id
            and tg.ativo = true
            and (v_produto.turma_id is null or tg.turma_id = v_produto.turma_id)
            and (v_produto.curso_id is null or t.curso_id = v_produto.curso_id)
        )
      )
    order by pa.termina_em desc
  loop
    if v_periodo.grupo_id is null then
      continue;
    end if;

    perform pg_catalog.pg_advisory_xact_lock(
      pg_catalog.hashtextextended(new.aluno_id::text || ':' || v_periodo.grupo_id::text, 0)
    );

    insert into public.operacoes_grupo_whatsapp(
      pagamento_id, matricula_id, aluno_id, grupo_id, acao, status,
      tipo_concessao, periodo_base_id
    )
    select new.id, null, new.aluno_id, v_periodo.grupo_id,
           'adicionar', 'pendente', 'renovacao', v_periodo.id
    where exists (
      select 1 from public.grupos_whatsapp g
      where g.id = v_periodo.grupo_id and g.ativo = true and g.autorizado = true
        and g.disponivel_no_whatsapp = true
        and g.modo_operacao = 'operacao_controlada'
        and right(g.whatsapp_group_id, 5) = '@g.us'
    )
    on conflict (pagamento_id, grupo_id, acao) do nothing;
  end loop;

  return new;
end;
$function$;


-- Reivindicação: valida também o grupo de destino registrado no pagamento de renovação.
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
begin
  if p_worker_id is null or p_operacao_id is null then
    raise exception 'Worker e operação são obrigatórios.';
  end if;
  if p_lease_segundos is null or p_lease_segundos < 30 or p_lease_segundos > 900 then
    raise exception 'Lease deve estar entre 30 e 900 segundos.';
  end if;

  select o.aluno_id, o.grupo_id into v_aluno_id, v_grupo_id
  from public.operacoes_grupo_whatsapp o
  where o.id = p_operacao_id and o.acao = 'adicionar';

  if not found then
    raise exception 'Operação de inclusão não encontrada.';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(v_aluno_id::text || ':' || v_grupo_id::text, 0)
  );

  update public.operacoes_grupo_whatsapp o
  set status = 'indeterminada',
      ultimo_erro = 'Lease expirado; reconciliação externa obrigatória antes de nova tentativa.',
      worker_id = null,
      lease_token = null,
      lease_expires_at = null,
      updated_at = pg_catalog.now()
  where o.id = p_operacao_id
    and o.acao = 'adicionar'
    and o.status = 'processando'
    and (o.lease_expires_at is null or o.lease_expires_at <= pg_catalog.now());

  return query
  with candidato as (
    select o.id
    from public.operacoes_grupo_whatsapp o
    join public.alunos a on a.id = o.aluno_id
      and nullif(pg_catalog.btrim(a.telefone), '') is not null
    join public.grupos_whatsapp g on g.id = o.grupo_id
      and g.ativo = true
      and g.autorizado = true
      and g.disponivel_no_whatsapp = true
      and g.modo_operacao = 'operacao_controlada'
      and right(g.whatsapp_group_id, 5) = '@g.us'
    where o.id = p_operacao_id
      and o.acao = 'adicionar'
      and o.status in ('pendente', 'falha')
      and o.agendada_para <= pg_catalog.now()
      and (
        (
          o.tipo_concessao = 'primeira_concessao'
          and o.pagamento_id is not null
          and o.matricula_id is not null
          and exists (
            select 1
            from public.pagamentos pg
            join public.matriculas m on m.id = o.matricula_id
            join public.produtos pr on pr.id = coalesce(pg.produto_id, m.produto_id)
            join public.turmas t on t.id = m.turma_id
            join pg_catalog.pg_timezone_names tz on tz.name = t.fuso_horario
            join public.turmas_grupos_whatsapp tg
              on tg.turma_id = m.turma_id
             and tg.grupo_whatsapp_id = o.grupo_id
             and tg.ativo = true
            where pg.id = o.pagamento_id
              and pg.aluno_id = o.aluno_id
              and pg.matricula_id = o.matricula_id
              and pg.status = 'aprovado'
              and coalesce(pg.duracao_dias_contratada, pr.duracao_dias, 0) > 0
              and m.aluno_id = o.aluno_id
              and m.status = 'ativa'
              and t.inicio_em is not null
              and (
                ((t.inicio_em at time zone t.fuso_horario)
                  + pg_catalog.make_interval(
                      days => coalesce(pg.duracao_dias_contratada, pr.duracao_dias)
                    ))
                at time zone t.fuso_horario
              ) > pg_catalog.now()
          )
        )
        or
        (
          o.tipo_concessao = 'renovacao'
          and o.pagamento_id is not null
          and o.matricula_id is null
          and o.periodo_base_id is not null
          and exists (
            select 1
            from public.pagamentos pg
            join public.produtos pr
              on pr.id = pg.produto_id
             and pr.tipo = 'periodo_acesso'
            join public.periodos_acesso pa
              on pa.id = o.periodo_base_id
             and pa.aluno_id = o.aluno_id
             and pa.grupo_id = o.grupo_id
            where pg.id = o.pagamento_id
              and pg.aluno_id = o.aluno_id
              and pg.status = 'aprovado'
              and (pg.grupo_id is null or pg.grupo_id = o.grupo_id)
              and coalesce(pg.duracao_dias_contratada, pr.duracao_dias) > 0
              and pa.status in ('ativo', 'agendado')
              and pa.termina_em > pg_catalog.now()
          )
        )
        or
        (
          o.tipo_concessao = 'reinsercao'
          and o.pagamento_id is null
          and o.matricula_id is null
          and o.periodo_origem_id is not null
          and exists (
            select 1
            from public.periodos_acesso pa
            where pa.id = o.periodo_origem_id
              and pa.aluno_id = o.aluno_id
              and pa.grupo_id = o.grupo_id
              and pa.status in ('ativo', 'agendado')
              and pa.termina_em > pg_catalog.now()
          )
        )
      )
      and not exists (
        select 1
        from public.operacoes_grupo_whatsapp rem
        where rem.aluno_id = o.aluno_id
          and rem.grupo_id = o.grupo_id
          and rem.acao = 'remover'
          and rem.status in ('processando', 'indeterminada')
      )
    for update of o skip locked
  ),
  atualizada as (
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
    from candidato c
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
    coalesce(pg.duracao_dias_contratada, pr.duracao_dias),
    t.inicio_em,
    coalesce(t.fuso_horario, 'America/Recife'),
    a.tipo_concessao,
    a.periodo_origem_id,
    a.periodo_base_id
  from atualizada a
  join public.alunos al on al.id = a.aluno_id
  join public.grupos_whatsapp g on g.id = a.grupo_id
  left join public.pagamentos pg on pg.id = a.pagamento_id
  left join public.matriculas m on m.id = a.matricula_id
  left join public.produtos pr on pr.id = coalesce(pg.produto_id, m.produto_id)
  left join public.turmas t on t.id = m.turma_id;
end;
$function$;

revoke all on function public.reivindicar_inclusao_especifica_grupo_whatsapp(uuid,uuid,integer)
  from public, anon, authenticated;
grant execute on function public.reivindicar_inclusao_especifica_grupo_whatsapp(uuid,uuid,integer)
  to service_role;


-- Confirmação: somente evidência conclusiva de presença autoriza a concessão.
-- O tipo explícito da operação é a única fonte para distinguir reinserção.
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
  v_produto public.produtos%rowtype;
  v_duracao integer;
  v_inicio timestamptz;
  v_fim timestamptz;
  v_fuso text;
  v_participacao_id uuid;
  v_periodo_id uuid;
  v_status_periodo text;
  v_reinsercao boolean;
  v_historico jsonb;
  v_evento jsonb;
begin
  select * into v_op
  from public.operacoes_grupo_whatsapp
  where id = p_operacao_id;

  if not found or v_op.acao <> 'adicionar' then
    raise exception 'Operação de inclusão não encontrada.';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(v_op.aluno_id::text || ':' || v_op.grupo_id::text, 0)
  );

  select * into v_op
  from public.operacoes_grupo_whatsapp
  where id = p_operacao_id
  for update;

  if not found
     or v_op.acao <> 'adicionar'
     or v_op.status <> 'processando'
     or v_op.worker_id is distinct from p_worker_id
     or v_op.lease_token is distinct from p_lease_token
     or v_op.lease_expires_at is null
     or v_op.lease_expires_at <= pg_catalog.now() then
    raise exception 'Lease inválido, expirado ou pertencente a outro worker.';
  end if;

  if p_resultado is null
     or pg_catalog.jsonb_typeof(p_resultado) <> 'object'
     or (p_resultado->'consulta_conclusiva') is distinct from 'true'::jsonb
     or (p_resultado->'consulta_whatsapp_confirmada') is distinct from 'true'::jsonb
     or (p_resultado->'membro_encontrado') is distinct from 'true'::jsonb
     or not (
       (p_resultado->'membro_ja_estava_no_grupo') = 'true'::jsonb
       or (p_resultado->'consulta_posterior_confirmada') = 'true'::jsonb
     ) then
    raise exception 'A inclusão exige consulta conclusiva que comprove a presença atual do aluno no WhatsApp.';
  end if;

  if v_op.tipo_concessao not in ('primeira_concessao', 'renovacao', 'reinsercao') then
    raise exception 'Tipo de concessão inválido.';
  end if;

  select * into v_g
  from public.grupos_whatsapp g
  where g.id = v_op.grupo_id
    and g.ativo = true
    and g.autorizado = true
    and g.disponivel_no_whatsapp = true
    and g.modo_operacao = 'operacao_controlada'
    and right(g.whatsapp_group_id, 5) = '@g.us';

  if not found then
    raise exception 'Grupo inativo, não autorizado ou indisponível.';
  end if;

  select * into v_part
  from public.participacoes_grupo
  where aluno_id = v_op.aluno_id
    and grupo_id = v_op.grupo_id
  for update;

  v_reinsercao := v_op.tipo_concessao = 'reinsercao';

  if found then
    update public.participacoes_grupo
    set status = 'membro',
        entrou_em = coalesce(entrou_em, pg_catalog.now()),
        saiu_em = null,
        reinserido_em = case
          when v_reinsercao then pg_catalog.now()
          else reinserido_em
        end
    where id = v_part.id
    returning id into v_participacao_id;
  else
    insert into public.participacoes_grupo (
      aluno_id, grupo_id, status, entrou_em
    )
    values (
      v_op.aluno_id, v_op.grupo_id, 'membro', pg_catalog.now()
    )
    returning id into v_participacao_id;
  end if;

  if v_op.tipo_concessao = 'reinsercao' then
    if v_op.pagamento_id is not null
       or v_op.matricula_id is not null
       or v_op.periodo_origem_id is null then
      raise exception 'Referências inválidas para reinserção.';
    end if;

    select * into v_periodo
    from public.periodos_acesso
    where id = v_op.periodo_origem_id
      and aluno_id = v_op.aluno_id
      and grupo_id = v_op.grupo_id
    for update;

    if not found
       or v_periodo.status not in ('ativo', 'agendado')
       or v_periodo.termina_em <= pg_catalog.now() then
      raise exception 'Período original não está vigente; reinserção bloqueada.';
    end if;

    v_periodo_id := v_periodo.id;
    v_inicio := v_periodo.inicio_em;
    v_fim := v_periodo.termina_em;
    v_status_periodo := v_periodo.status;

  elsif v_op.tipo_concessao = 'renovacao' then
    if v_op.pagamento_id is null
       or v_op.matricula_id is not null
       or v_op.periodo_base_id is null
       or v_op.periodo_origem_id is not null then
      raise exception 'Referências inválidas para renovação.';
    end if;

    select * into v_pg
    from public.pagamentos
    where id = v_op.pagamento_id
      and aluno_id = v_op.aluno_id
      and status = 'aprovado'
      and matricula_id is null
      and (grupo_id is null or grupo_id = v_op.grupo_id)
    for update;

    if not found then
      raise exception 'Pagamento aprovado da renovação não encontrado.';
    end if;

    -- A ativação do produto é exigida no registro da compra. Uma desativação
    -- posterior não invalida um pagamento aprovado nem impede sua entrega.
    select * into v_produto
    from public.produtos
    where id = v_pg.produto_id
      and tipo = 'periodo_acesso';

    if not found then
      raise exception 'Produto de renovação não encontrado ou incompatível.';
    end if;

    v_duracao := coalesce(
      nullif(v_pg.duracao_dias_contratada, 0),
      v_produto.duracao_dias
    );

    if v_duracao is null or v_duracao <= 0 then
      raise exception 'Duração contratada da renovação inválida.';
    end if;

    select * into v_periodo
    from public.periodos_acesso
    where id = v_op.periodo_base_id
      and aluno_id = v_op.aluno_id
      and grupo_id = v_op.grupo_id
    for update;

    if not found
       or v_periodo.status not in ('ativo', 'agendado')
       or v_periodo.termina_em <= pg_catalog.now() then
      raise exception 'Período-base da renovação não está vigente.';
    end if;

    select t.fuso_horario into v_fuso
    from public.turmas_grupos_whatsapp tg
    join public.turmas t on t.id = tg.turma_id
    where tg.grupo_whatsapp_id = v_op.grupo_id
      and tg.ativo = true
      and (v_produto.turma_id is null or tg.turma_id = v_produto.turma_id)
      and (v_produto.curso_id is null or t.curso_id = v_produto.curso_id)
    order by tg.created_at, tg.id
    limit 1;

    v_fuso := coalesce(v_fuso, 'America/Recife');

    if not exists (
      select 1 from pg_catalog.pg_timezone_names z where z.name = v_fuso
    ) then
      raise exception 'Fuso horário inválido para renovação.';
    end if;

    v_inicio := v_periodo.termina_em;
    v_fim := (
      (v_inicio at time zone v_fuso)
      + pg_catalog.make_interval(days => v_duracao)
    ) at time zone v_fuso;

    if v_fim <= v_inicio then
      raise exception 'Término calculado inválido para renovação.';
    end if;

    v_status_periodo := case
      when v_inicio > pg_catalog.now() then 'agendado'
      else 'ativo'
    end;

    insert into public.periodos_acesso (
      aluno_id, grupo_id, pagamento_id, inicio_em,
      termina_em, status, renovado_de
    )
    values (
      v_op.aluno_id, v_op.grupo_id, v_op.pagamento_id,
      v_inicio, v_fim, v_status_periodo, v_periodo.id
    )
    on conflict (pagamento_id, grupo_id)
      where pagamento_id is not null and grupo_id is not null
    do nothing
    returning id into v_periodo_id;

    if v_periodo_id is null then
      select pa.* into v_periodo
      from public.periodos_acesso pa
      where pa.pagamento_id = v_op.pagamento_id
        and pa.grupo_id = v_op.grupo_id
      limit 1;

      if not found
         or v_periodo.renovado_de is distinct from v_op.periodo_base_id
         or v_periodo.inicio_em is distinct from v_inicio
         or v_periodo.termina_em is distinct from v_fim
         or v_periodo.status is distinct from v_status_periodo then
        raise exception 'Já existe período para este pagamento com origem ou validade incompatível.';
      end if;

      v_periodo_id := v_periodo.id;
    end if;

  elsif v_op.tipo_concessao = 'primeira_concessao' then
    if v_op.pagamento_id is null
       or v_op.matricula_id is null
       or v_op.periodo_origem_id is not null
       or v_op.periodo_base_id is not null then
      raise exception 'Referências inválidas para primeira concessão.';
    end if;

    select * into v_pg
    from public.pagamentos
    where id = v_op.pagamento_id
      and aluno_id = v_op.aluno_id
      and matricula_id = v_op.matricula_id
      and status = 'aprovado'
    for update;

    if not found then
      raise exception 'Pagamento aprovado da primeira concessão não encontrado.';
    end if;

    select * into v_m
    from public.matriculas
    where id = v_op.matricula_id
      and aluno_id = v_op.aluno_id
      and status = 'ativa';

    if not found then
      raise exception 'Matrícula ativa não encontrada.';
    end if;

    select * into v_t
    from public.turmas
    where id = v_m.turma_id;

    if not found or v_t.inicio_em is null then
      raise exception 'Turma sem início_em oficial; concessão bloqueada.';
    end if;

    v_fuso := v_t.fuso_horario;

    if not exists (
      select 1 from pg_catalog.pg_timezone_names z where z.name = v_fuso
    ) then
      raise exception 'Fuso horário da turma inválido.';
    end if;

    if not exists (
      select 1
      from public.turmas_grupos_whatsapp tg
      where tg.turma_id = v_m.turma_id
        and tg.grupo_whatsapp_id = v_op.grupo_id
        and tg.ativo = true
    ) then
      raise exception 'Grupo não está relacionado ativamente à turma da matrícula.';
    end if;

    select pr.* into v_produto
    from public.produtos pr
    where pr.id = coalesce(v_m.produto_id, v_pg.produto_id);

    if not found then
      raise exception 'Produto da primeira concessão não encontrado.';
    end if;

    v_duracao := coalesce(
      nullif(v_pg.duracao_dias_contratada, 0),
      v_produto.duracao_dias
    );

    if v_duracao is null or v_duracao <= 0 then
      raise exception 'Duração contratada da primeira concessão inválida.';
    end if;

    v_inicio := v_t.inicio_em;
    v_fim := (
      (v_inicio at time zone v_fuso)
      + pg_catalog.make_interval(days => v_duracao)
    ) at time zone v_fuso;

    if v_fim <= v_inicio or v_fim <= pg_catalog.now() then
      raise exception 'A validade calculada a partir do início oficial da turma já expirou.';
    end if;

    v_status_periodo := case
      when v_inicio > pg_catalog.now() then 'agendado'
      else 'ativo'
    end;

    insert into public.periodos_acesso (
      aluno_id, matricula_id, grupo_id, pagamento_id,
      inicio_em, termina_em, status
    )
    values (
      v_op.aluno_id, v_op.matricula_id, v_op.grupo_id, v_op.pagamento_id,
      v_inicio, v_fim, v_status_periodo
    )
    on conflict (pagamento_id, grupo_id)
      where pagamento_id is not null and grupo_id is not null
    do nothing
    returning id into v_periodo_id;

    if v_periodo_id is null then
      select pa.* into v_periodo
      from public.periodos_acesso pa
      where pa.pagamento_id = v_op.pagamento_id
        and pa.grupo_id = v_op.grupo_id
      limit 1;

      if not found
         or v_periodo.inicio_em is distinct from v_inicio
         or v_periodo.termina_em is distinct from v_fim
         or v_periodo.status is distinct from v_status_periodo
         or v_periodo.matricula_id is distinct from v_op.matricula_id then
        raise exception 'Já existe período para esta primeira concessão com matrícula ou validade incompatível.';
      end if;

      v_periodo_id := v_periodo.id;
    end if;
  end if;

  v_historico := case
    when pg_catalog.jsonb_typeof(v_op.resultado->'confirmacoes') = 'array'
      then v_op.resultado->'confirmacoes'
    else '[]'::jsonb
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

  update public.operacoes_grupo_whatsapp
  set status = 'concluida',
      concluido_em = pg_catalog.now(),
      id_externo = p_id_externo,
      resultado = coalesce(v_op.resultado, '{}'::jsonb)
        || pg_catalog.jsonb_build_object(
          'confirmacoes',
          v_historico || pg_catalog.jsonb_build_array(v_evento)
        ),
      worker_id = null,
      lease_token = null,
      lease_expires_at = null,
      updated_at = pg_catalog.now(),
      ultimo_erro = null
  where id = v_op.id;

  return query
  select v_op.id, v_participacao_id, v_periodo_id,
         v_inicio, v_fim, v_status_periodo, v_reinsercao;
end;
$function$;


-- Reconciliação de inclusão: exige consulta conclusiva e decisão explícita.
-- Ausência comprovada só reabre a fila se a concessão ainda for elegível.
create or replace function public.reconciliar_operacao_grupo_whatsapp(
  p_operacao_id uuid,
  p_membro_encontrado boolean,
  p_resultado_consulta jsonb default '{}'::jsonb,
  p_observacao text default null::text
)
returns table(
  operacao_id uuid,
  status_final text,
  participacao_id uuid,
  periodo_acesso_id uuid,
  inicio_em timestamptz,
  termina_em timestamptz
)
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_op public.operacoes_grupo_whatsapp%rowtype;
  v_worker uuid := pg_catalog.gen_random_uuid();
  v_token uuid := pg_catalog.gen_random_uuid();
  v_confirmacao record;
  v_historico jsonb;
  v_evento jsonb;
  v_resultado jsonb;
  v_elegivel boolean := false;
begin
  if p_membro_encontrado is null then
    raise exception 'Informe explicitamente se o aluno foi encontrado no grupo.';
  end if;

  if p_resultado_consulta is null
     or pg_catalog.jsonb_typeof(p_resultado_consulta) <> 'object'
     or (p_resultado_consulta->'consulta_conclusiva') is distinct from 'true'::jsonb
     or (p_resultado_consulta->'membro_encontrado')
          is distinct from pg_catalog.to_jsonb(p_membro_encontrado) then
    raise exception 'Reconciliação exige consulta conclusiva e resultado coerente com a presença informada.';
  end if;

  select * into v_op
  from public.operacoes_grupo_whatsapp
  where id = p_operacao_id;

  if not found or v_op.acao <> 'adicionar' then
    raise exception 'Operação de inclusão não encontrada.';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(v_op.aluno_id::text || ':' || v_op.grupo_id::text, 0)
  );

  select * into v_op
  from public.operacoes_grupo_whatsapp
  where id = p_operacao_id
  for update;

  if not found
     or v_op.acao <> 'adicionar'
     or v_op.status <> 'indeterminada' then
    raise exception 'Somente inclusões indeterminadas podem ser reconciliadas.';
  end if;

  v_historico := case
    when pg_catalog.jsonb_typeof(v_op.resultado->'reconciliacoes') = 'array'
      then v_op.resultado->'reconciliacoes'
    else '[]'::jsonb
  end;

  v_evento := pg_catalog.jsonb_build_object(
    'registrada_em', pg_catalog.now(),
    'membro_encontrado', p_membro_encontrado,
    'consulta', p_resultado_consulta,
    'observacao', p_observacao
  );

  v_resultado := coalesce(v_op.resultado, '{}'::jsonb)
    || pg_catalog.jsonb_build_object(
      'reconciliacoes',
      v_historico || pg_catalog.jsonb_build_array(v_evento)
    );

  if p_membro_encontrado = false then
    if v_op.tipo_concessao = 'primeira_concessao' then
      select exists (
        select 1
        from public.pagamentos pg
        join public.matriculas m
          on m.id = v_op.matricula_id
         and m.aluno_id = v_op.aluno_id
         and m.status = 'ativa'
        join public.turmas t on t.id = m.turma_id
        join public.produtos pr
          on pr.id = coalesce(m.produto_id, pg.produto_id)
        join public.turmas_grupos_whatsapp tg
          on tg.turma_id = m.turma_id
         and tg.grupo_whatsapp_id = v_op.grupo_id
         and tg.ativo = true
        where pg.id = v_op.pagamento_id
          and pg.aluno_id = v_op.aluno_id
          and pg.matricula_id = v_op.matricula_id
          and pg.status = 'aprovado'
          and t.inicio_em is not null
          and coalesce(nullif(pg.duracao_dias_contratada, 0), pr.duracao_dias) > 0
          and exists (
            select 1 from pg_catalog.pg_timezone_names z
            where z.name = t.fuso_horario
          )
          and (
            ((t.inicio_em at time zone t.fuso_horario)
              + pg_catalog.make_interval(
                  days => coalesce(nullif(pg.duracao_dias_contratada, 0), pr.duracao_dias)
                ))
            at time zone t.fuso_horario
          ) > pg_catalog.now()
      ) into v_elegivel;

    elsif v_op.tipo_concessao = 'renovacao' then
      select exists (
        select 1
        from public.pagamentos pg
        join public.produtos pr
          on pr.id = pg.produto_id
         and pr.tipo = 'periodo_acesso'
        join public.periodos_acesso pa
          on pa.id = v_op.periodo_base_id
         and pa.aluno_id = v_op.aluno_id
         and pa.grupo_id = v_op.grupo_id
        where pg.id = v_op.pagamento_id
          and pg.aluno_id = v_op.aluno_id
          and pg.status = 'aprovado'
          and pg.matricula_id is null
          and (pg.grupo_id is null or pg.grupo_id = v_op.grupo_id)
          and coalesce(nullif(pg.duracao_dias_contratada, 0), pr.duracao_dias) > 0
          and pa.status in ('ativo', 'agendado')
          and pa.termina_em > pg_catalog.now()
      ) into v_elegivel;

    elsif v_op.tipo_concessao = 'reinsercao' then
      select exists (
        select 1
        from public.periodos_acesso pa
        where pa.id = v_op.periodo_origem_id
          and pa.aluno_id = v_op.aluno_id
          and pa.grupo_id = v_op.grupo_id
          and pa.status in ('ativo', 'agendado')
          and pa.termina_em > pg_catalog.now()
      ) into v_elegivel;
    end if;

    if v_elegivel then
      update public.operacoes_grupo_whatsapp
      set status = 'pendente',
          agendada_para = pg_catalog.now(),
          worker_id = null,
          lease_token = null,
          lease_expires_at = null,
          ultimo_erro = left(coalesce(
            p_observacao,
            'Reconciliação conclusiva confirmou ausência; operação liberada para nova tentativa.'
          ), 2000),
          resultado = v_resultado,
          updated_at = pg_catalog.now()
      where id = v_op.id;

      return query
      select v_op.id, 'pendente'::text,
             null::uuid, null::uuid, null::timestamptz, null::timestamptz;
      return;
    end if;

    update public.operacoes_grupo_whatsapp
    set status = 'cancelada',
        worker_id = null,
        lease_token = null,
        lease_expires_at = null,
        ultimo_erro = left(coalesce(
          p_observacao,
          'Reconciliação confirmou ausência, mas a concessão não é mais elegível.'
        ), 2000),
        resultado = v_resultado,
        updated_at = pg_catalog.now()
    where id = v_op.id;

    return query
    select v_op.id, 'cancelada'::text,
           null::uuid, null::uuid, null::timestamptz, null::timestamptz;
    return;
  end if;

  -- O aluno já está no grupo: confirma a concessão sem repetir a mutação externa.
  update public.operacoes_grupo_whatsapp
  set status = 'processando',
      worker_id = v_worker,
      lease_token = v_token,
      lease_expires_at = pg_catalog.now() + interval '2 minutes',
      iniciado_em = pg_catalog.now(),
      resultado = v_resultado,
      ultimo_erro = null,
      updated_at = pg_catalog.now()
  where id = v_op.id;

  select * into v_confirmacao
  from public.confirmar_inclusao_grupo_whatsapp(
    v_op.id,
    v_worker,
    v_token,
    null,
    v_resultado || pg_catalog.jsonb_build_object(
      'reconciliacao', true,
      'consulta_conclusiva', true,
      'consulta_whatsapp_confirmada', true,
      'membro_encontrado', true,
      'membro_ja_estava_no_grupo', true
    )
  );

  return query
  select v_op.id, 'concluida'::text,
         v_confirmacao.participacao_id,
         v_confirmacao.periodo_acesso_id,
         v_confirmacao.inicio_em,
         v_confirmacao.termina_em;
end;
$function$;

revoke all on function public.confirmar_inclusao_grupo_whatsapp(uuid,uuid,uuid,text,jsonb)
  from public, anon, authenticated;
grant execute on function public.confirmar_inclusao_grupo_whatsapp(uuid,uuid,uuid,text,jsonb)
  to service_role;

revoke all on function public.reconciliar_operacao_grupo_whatsapp(uuid,boolean,jsonb,text)
  from public, anon, authenticated;
grant execute on function public.reconciliar_operacao_grupo_whatsapp(uuid,boolean,jsonb,text)
  to service_role;


-- Compatibilidade: a RPC legada delega para a reconciliação única e segura.
create or replace function public.reconciliar_inclusao_grupo_whatsapp(
  p_operacao_id uuid,
  p_membro_encontrado boolean,
  p_resultado_consulta jsonb default '{}'::jsonb,
  p_observacao text default null::text
)
returns text
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_status text;
begin
  select r.status_final into v_status
  from public.reconciliar_operacao_grupo_whatsapp(
    p_operacao_id,
    p_membro_encontrado,
    p_resultado_consulta,
    p_observacao
  ) r;

  if v_status is null then
    raise exception 'A reconciliação não retornou um status final.';
  end if;

  return v_status;
end;
$function$;

revoke all on function public.registrar_renovacao_acesso(uuid,uuid,uuid,text,text,text)
  from public, anon, authenticated;
grant execute on function public.registrar_renovacao_acesso(uuid,uuid,uuid,text,text,text)
  to service_role;

revoke all on function public.reconciliar_inclusao_grupo_whatsapp(uuid,boolean,jsonb,text)
  from public, anon, authenticated;
grant execute on function public.reconciliar_inclusao_grupo_whatsapp(uuid,boolean,jsonb,text)
  to service_role;

commit;
