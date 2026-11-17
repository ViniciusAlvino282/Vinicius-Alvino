-- Concessoes integradas: pagamento prepara operacao; presenca confirmada concede acesso.
-- Depende de 20261116210000_concessoes_e_reinsercao.sql e
-- 20261117200000_seguranca_remocao_reconciliacao.sql.
-- Aplicacao deliberada: revisar e testar em homologacao antes de executar.
begin;

alter table public.operacoes_grupo_whatsapp
  add column if not exists periodo_base_id uuid;

do $$
begin
  if not exists (
    select 1 from pg_constraint
    where conrelid = 'public.operacoes_grupo_whatsapp'::regclass
      and conname = 'operacoes_grupo_whatsapp_periodo_base_fkey'
  ) then
    alter table public.operacoes_grupo_whatsapp
      add constraint operacoes_grupo_whatsapp_periodo_base_fkey
      foreign key (periodo_base_id) references public.periodos_acesso(id)
      on delete restrict;
  end if;
end;
$$;

create index if not exists operacoes_grupo_whatsapp_periodo_base_idx
  on public.operacoes_grupo_whatsapp(periodo_base_id)
  where periodo_base_id is not null;

alter table public.operacoes_grupo_whatsapp
  drop constraint if exists operacoes_grupo_whatsapp_periodo_base_tipo_check;
alter table public.operacoes_grupo_whatsapp
  add constraint operacoes_grupo_whatsapp_periodo_base_tipo_check
  check (
    (tipo_concessao = 'renovacao' and periodo_base_id is not null)
    or
    (tipo_concessao <> 'renovacao' and periodo_base_id is null)
  );

-- Evita dois periodos para o mesmo pagamento/grupo em confirmacoes concorrentes.
create unique index if not exists periodos_acesso_pagamento_grupo_uidx
  on public.periodos_acesso(pagamento_id, grupo_id)
  where pagamento_id is not null and grupo_id is not null;

-- O Trigger apenas ativa/prepara a operacao. Nunca cria periodo de acesso.
-- Renovacoes usam o periodo vigente como base; a validade so e criada na confirmacao.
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
    join public.grupos_whatsapp g on g.id = pa.grupo_id
    left join public.turmas t on t.id = g.turma_id
    where pa.aluno_id = new.aluno_id
      and pa.status in ('ativo','agendado')
      and pa.termina_em > pg_catalog.now()
      and (v_produto.turma_id is null or t.id = v_produto.turma_id)
      and (v_produto.curso_id is null or t.curso_id = v_produto.curso_id)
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

-- Reivindica somente uma operacao explicita, com contrato comum aos tres tipos.
drop function if exists public.reivindicar_inclusao_especifica_grupo_whatsapp(uuid,uuid,integer);
create function public.reivindicar_inclusao_especifica_grupo_whatsapp(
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
        (o.tipo_concessao = 'renovacao'
          and o.pagamento_id is not null and o.matricula_id is null
          and o.periodo_base_id is not null
          and exists (
            select 1 from public.pagamentos pg
            join public.produtos pr on pr.id = pg.produto_id and pr.tipo = 'periodo_acesso'
            join public.periodos_acesso pa on pa.id = o.periodo_base_id
              and pa.aluno_id = o.aluno_id and pa.grupo_id = o.grupo_id
            where pg.id = o.pagamento_id and pg.aluno_id = o.aluno_id
              and pg.status = 'aprovado' and coalesce(pg.duracao_dias_contratada, pr.duracao_dias) > 0
              and pa.status in ('ativo','agendado') and pa.termina_em > pg_catalog.now()
          ))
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
    t.inicio_em, coalesce(t.fuso_horario, 'America/Recife'),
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

  if v_op.status <> 'processando'
     or v_op.worker_id is distinct from p_worker_id
     or v_op.lease_token is distinct from p_lease_token
     or v_op.lease_expires_at is null
     or v_op.lease_expires_at <= pg_catalog.now() then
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
      and status = 'aprovado' and matricula_id is null
    for update;
    if not found then raise exception 'Pagamento aprovado da renovacao nao encontrado.'; end if;

    select pr.duracao_dias into v_duracao
    from public.produtos pr
    where pr.id = v_pg.produto_id and pr.tipo = 'periodo_acesso';
    v_duracao := coalesce(nullif(v_pg.duracao_dias_contratada, 0), v_duracao);
    if v_duracao is null or v_duracao <= 0 then
      raise exception 'Duracao contratada da renovacao invalida.';
    end if;

    select * into v_periodo
    from public.periodos_acesso
    where id = v_op.periodo_base_id and aluno_id = v_op.aluno_id
      and grupo_id = v_op.grupo_id
    for update;
    if not found or v_periodo.status not in ('ativo','agendado')
       or v_periodo.termina_em <= pg_catalog.now() then
      raise exception 'Periodo-base da renovacao nao esta vigente.';
    end if;

    v_fuso := coalesce(
      (select t.fuso_horario from public.grupos_whatsapp g
       left join public.turmas t on t.id = g.turma_id where g.id = v_op.grupo_id),
      'America/Recife'
    );
    if not exists(select 1 from pg_catalog.pg_timezone_names z where z.name = v_fuso) then
      raise exception 'Fuso horario invalido.';
    end if;
    v_inicio := v_periodo.termina_em;
    v_fim := ((v_inicio at time zone v_fuso) + pg_catalog.make_interval(days => v_duracao)) at time zone v_fuso;
    if v_fim <= v_inicio then raise exception 'Termino calculado invalido para renovacao.'; end if;
    v_status_periodo := case when v_inicio > pg_catalog.now() then 'agendado' else 'ativo' end;

    insert into public.periodos_acesso(
      aluno_id, grupo_id, pagamento_id, inicio_em, termina_em, status, renovado_de
    ) values (
      v_op.aluno_id, v_op.grupo_id, v_op.pagamento_id,
      v_inicio, v_fim, v_status_periodo, v_periodo.id
    )
    returning id into v_periodo_id;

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

  update public.operacoes_grupo_whatsapp
  set status = 'concluida',
      concluido_em = pg_catalog.now(),
      id_externo = p_id_externo,
      resultado = coalesce(v_op.resultado, '{}'::jsonb)
        || pg_catalog.jsonb_build_object(
          'confirmacoes', v_historico || pg_catalog.jsonb_build_array(v_evento)
        ),
      worker_id = null, lease_token = null, lease_expires_at = null,
      updated_at = pg_catalog.now(), ultimo_erro = null
  where id = v_op.id;

  return query select v_op.id, v_participacao_id, v_periodo_id,
    v_inicio, v_fim, v_status_periodo, v_reinsercao;
end;
$function$;

-- Reconcilia uma inclusao indeterminada. So confirma com consulta conclusiva.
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
  v_op public.operacoes_grupo_whatsapp%rowtype;
  v_worker uuid := pg_catalog.gen_random_uuid();
  v_token uuid := pg_catalog.gen_random_uuid();
  v_historico jsonb;
  v_evento jsonb;
begin
  if p_membro_encontrado is null
     or p_resultado_consulta is null
     or pg_catalog.jsonb_typeof(p_resultado_consulta) <> 'object'
     or coalesce((p_resultado_consulta->>'consulta_conclusiva')::boolean, false) is not true then
    raise exception 'Informe resultado conclusivo da consulta de participantes.';
  end if;

  select * into v_op from public.operacoes_grupo_whatsapp where id = p_operacao_id;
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

  if v_op.status <> 'indeterminada' then
    raise exception 'Somente inclusoes indeterminadas podem ser reconciliadas.';
  end if;

  v_historico := case
    when pg_catalog.jsonb_typeof(v_op.resultado->'reconciliacoes') = 'array'
      then v_op.resultado->'reconciliacoes' else '[]'::jsonb
  end;
  v_evento := pg_catalog.jsonb_build_object(
    'registrada_em', pg_catalog.now(),
    'membro_encontrado', p_membro_encontrado,
    'consulta', p_resultado_consulta,
    'observacao', p_observacao
  );

  if p_membro_encontrado then
    update public.operacoes_grupo_whatsapp
    set status = 'processando', worker_id = v_worker, lease_token = v_token,
        lease_expires_at = pg_catalog.now() + interval '2 minutes',
        iniciado_em = pg_catalog.now(),
        resultado = coalesce(v_op.resultado, '{}'::jsonb)
          || pg_catalog.jsonb_build_object(
            'reconciliacoes', v_historico || pg_catalog.jsonb_build_array(v_evento)
          ),
        updated_at = pg_catalog.now()
    where id = v_op.id;

    perform public.confirmar_inclusao_grupo_whatsapp(
      v_op.id, v_worker, v_token, null,
      p_resultado_consulta || pg_catalog.jsonb_build_object(
        'consulta_whatsapp_confirmada', true,
        'membro_encontrado', true,
        'membro_ja_estava_no_grupo', true,
        'reconciliacao', true
      )
    );
    return 'concluida';
  end if;

  update public.operacoes_grupo_whatsapp
  set status = 'falha',
      agendada_para = pg_catalog.now() + interval '5 minutes',
      ultimo_erro = left(coalesce(p_observacao,
        'Reconciliacao conclusiva: participante ausente; operacao liberada para nova tentativa.'), 2000),
      resultado = coalesce(v_op.resultado, '{}'::jsonb)
        || pg_catalog.jsonb_build_object(
          'reconciliacoes', v_historico || pg_catalog.jsonb_build_array(v_evento)
        ),
      worker_id = null, lease_token = null, lease_expires_at = null,
      updated_at = pg_catalog.now()
  where id = v_op.id;

  return 'falha';
end;
$function$;

revoke all on function public.ativar_matricula_apos_pagamento() from public, anon, authenticated;
grant execute on function public.ativar_matricula_apos_pagamento() to service_role;

revoke all on function public.reivindicar_inclusao_especifica_grupo_whatsapp(uuid,uuid,integer)
  from public, anon, authenticated;
grant execute on function public.reivindicar_inclusao_especifica_grupo_whatsapp(uuid,uuid,integer)
  to service_role;

revoke all on function public.confirmar_inclusao_grupo_whatsapp(uuid,uuid,uuid,text,jsonb)
  from public, anon, authenticated;
grant execute on function public.confirmar_inclusao_grupo_whatsapp(uuid,uuid,uuid,text,jsonb)
  to service_role;

revoke all on function public.reconciliar_inclusao_grupo_whatsapp(uuid,boolean,jsonb,text)
  from public, anon, authenticated;
grant execute on function public.reconciliar_inclusao_grupo_whatsapp(uuid,boolean,jsonb,text)
  to service_role;

commit;
