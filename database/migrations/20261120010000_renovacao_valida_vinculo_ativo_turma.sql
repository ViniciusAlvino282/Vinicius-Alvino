-- Corrige validacao de renovacao para usar vinculo canonico turma-grupo ativo.
-- Preserva assinatura, regras de idempotencia e fluxo de concessao.
begin;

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
#variable_conflict use_column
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

  -- Vinculo canonico N:N: grupos_whatsapp.turma_id e legado e pode ser NULL.
  -- Exige vinculo ativo que corresponda simultaneamente ao curso e a turma
  -- definidos pelo produto, sem aceitar vinculos de turmas diferentes.
  if not exists (
    select 1
    from public.turmas_grupos_whatsapp tg
    join public.turmas t on t.id = tg.turma_id
    where tg.grupo_whatsapp_id = p_grupo_id
      and tg.ativo = true
      and (v_produto.turma_id is null or tg.turma_id = v_produto.turma_id)
      and (v_produto.curso_id is null or t.curso_id = v_produto.curso_id)
  ) then
    raise exception 'O produto nao corresponde a turma/curso de vinculo ativo do grupo informado.';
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
  on conflict (pagamento_id, grupo_id, acao) do nothing;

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

commit;