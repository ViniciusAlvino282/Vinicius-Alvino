-- Criacao controlada de grupos por turma e compartilhamento futuro.
-- Depende do esquema operacional de cursos, turmas e grupos WhatsApp existente.
-- Esta migration e versionada para revisao; nao aplicar automaticamente.

begin;

-- Um grupo pode atender varias turmas, mas cada turma pode ter somente
-- um vinculo ativo. Vinculos inativos permanecem como historico.
insert into public.turmas_grupos_whatsapp (turma_id, grupo_whatsapp_id, ativo)
select g.turma_id, g.id, true
from public.grupos_whatsapp g
where g.turma_id is not null
  and g.ativo = true
on conflict (turma_id, grupo_whatsapp_id)
do update
set ativo = excluded.ativo,
    updated_at = pg_catalog.now()
where turmas_grupos_whatsapp.ativo is distinct from excluded.ativo;

do $$
begin
  if exists (
    select 1
    from public.turmas_grupos_whatsapp
    where ativo = true
    group by turma_id
    having count(*) > 1
  ) then
    raise exception
      'Existem turmas com mais de um grupo ativo. Corrija os vinculos antes desta migration.';
  end if;
end;
$$;

create unique index if not exists turmas_grupos_whatsapp_uma_ativa_por_turma_uidx
  on public.turmas_grupos_whatsapp (turma_id)
  where ativo = true;

-- A coluna grupos_whatsapp.turma_id permanece por compatibilidade historica.
-- A relacao canonica passa a ser turmas_grupos_whatsapp, permitindo N:N
-- quando uma acao explicita de mesclagem for implementada.

create table if not exists public.operacoes_criacao_grupo_whatsapp (
  id uuid primary key default gen_random_uuid(),
  turma_id uuid not null references public.turmas(id) on delete restrict,
  nome_grupo text not null,
  primeiro_aluno_id uuid not null references public.alunos(id) on delete restrict,
  primeira_matricula_id uuid not null references public.matriculas(id) on delete restrict,
  primeiro_pagamento_id uuid not null references public.pagamentos(id) on delete restrict,
  status text not null default 'processando'
    check (status in (
      'processando', 'grupo_criado', 'concluida',
      'falha', 'indeterminada', 'cancelada'
    )),
  worker_id uuid,
  lease_token uuid,
  lease_expires_at timestamptz,
  tentativas integer not null default 1 check (tentativas >= 0),
  chamada_externa_iniciada_em timestamptz,
  whatsapp_group_jid text,
  grupo_whatsapp_id uuid references public.grupos_whatsapp(id) on delete restrict,
  resultado jsonb not null default '{}'::jsonb,
  ultimo_erro text,
  iniciado_em timestamptz not null default now(),
  concluido_em timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint operacoes_criacao_grupo_whatsapp_jid_check
    check (
      whatsapp_group_jid is null
      or right(whatsapp_group_jid, 5) = '@g.us'
    ),
  constraint operacoes_criacao_grupo_whatsapp_lease_check
    check (
      (worker_id is null and lease_token is null and lease_expires_at is null)
      or
      (worker_id is not null and lease_token is not null and lease_expires_at is not null)
    )
);

comment on table public.operacoes_criacao_grupo_whatsapp is
  'Fila auditavel de criacao de grupos WhatsApp. Uma operacao indeterminada bloqueia nova criacao ate reconciliacao.';

create index if not exists operacoes_criacao_grupo_whatsapp_turma_idx
  on public.operacoes_criacao_grupo_whatsapp (turma_id, created_at desc);

create unique index if not exists operacoes_criacao_grupo_whatsapp_ativa_uidx
  on public.operacoes_criacao_grupo_whatsapp (turma_id)
  where status in ('processando', 'grupo_criado', 'indeterminada');

alter table public.operacoes_criacao_grupo_whatsapp enable row level security;
revoke all on table public.operacoes_criacao_grupo_whatsapp
  from public, anon, authenticated;

-- Reserva atomica por turma. A primeira pessoa e escolhida no banco, nunca
-- recebida livremente do worker. Sem aluno elegivel, nenhuma reserva e criada.
create or replace function public.reservar_criacao_grupo_whatsapp(
  p_turma_id uuid,
  p_worker_id uuid,
  p_lease_segundos integer default 240
)
returns table (
  status text,
  operacao_id uuid,
  lease_token uuid,
  lease_expires_at timestamptz,
  primeiro_aluno_id uuid,
  primeira_matricula_id uuid,
  primeiro_pagamento_id uuid,
  telefone text,
  nome_grupo text,
  whatsapp_group_jid text
)
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_turma public.turmas%rowtype;
  v_curso public.cursos%rowtype;
  v_aluno record;
  v_op public.operacoes_criacao_grupo_whatsapp%rowtype;
  v_token uuid;
  v_expira timestamptz;
  v_nome text;
begin
  if p_turma_id is null or p_worker_id is null then
    raise exception 'Turma e worker sao obrigatorios.';
  end if;
  if p_lease_segundos is null or p_lease_segundos < 30 or p_lease_segundos > 900 then
    raise exception 'Lease deve estar entre 30 e 900 segundos.';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(p_turma_id::text, 0)
  );

  select t.* into v_turma
  from public.turmas t
  where t.id = p_turma_id
  for update;

  if not found then
    raise exception 'Turma nao encontrada.';
  end if;

  select c.* into v_curso
  from public.cursos c
  where c.id = v_turma.curso_id;

  if not found then
    raise exception 'Curso da turma nao encontrado.';
  end if;

  v_nome := pg_catalog.left(
    pg_catalog.btrim(v_curso.nome || ' - ' || v_turma.nome),
    100
  );

  -- Grupo ativo ja vinculado: nunca criar um segundo grupo para a turma.
  return query
  select
    'grupo_existente'::text, null::uuid, null::uuid, null::timestamptz,
    null::uuid, null::uuid, null::uuid, null::text, v_nome,
    g.whatsapp_group_id
  from public.turmas_grupos_whatsapp tg
  join public.grupos_whatsapp g on g.id = tg.grupo_whatsapp_id
  where tg.turma_id = p_turma_id
    and tg.ativo = true
    and g.ativo = true
  limit 1;

  if found then
    return;
  end if;

  select op.* into v_op
  from public.operacoes_criacao_grupo_whatsapp op
  where op.turma_id = p_turma_id
    and op.status in ('processando', 'grupo_criado', 'indeterminada')
  order by op.created_at desc
  limit 1
  for update;

  if found then
    if v_op.status in ('processando', 'grupo_criado')
       and (v_op.lease_expires_at is null or v_op.lease_expires_at <= pg_catalog.now()) then
      if v_op.chamada_externa_iniciada_em is not null then
        update public.operacoes_criacao_grupo_whatsapp
        set status = 'indeterminada',
            ultimo_erro = 'Lease expirado apos inicio da chamada externa; reconciliacao obrigatoria.',
            worker_id = null, lease_token = null, lease_expires_at = null,
            updated_at = pg_catalog.now()
        where id = v_op.id;

        return query select
          'indeterminada'::text, v_op.id, null::uuid, null::timestamptz,
          v_op.primeiro_aluno_id, v_op.primeira_matricula_id,
          v_op.primeiro_pagamento_id, null::text, v_op.nome_grupo,
          v_op.whatsapp_group_jid;
        return;
      end if;

      update public.operacoes_criacao_grupo_whatsapp
      set status = 'falha',
          ultimo_erro = 'Lease expirado antes da chamada externa; nova tentativa segura.',
          worker_id = null, lease_token = null, lease_expires_at = null,
          updated_at = pg_catalog.now()
      where id = v_op.id;
    else
      return query select
        v_op.status, v_op.id, v_op.lease_token, v_op.lease_expires_at,
        v_op.primeiro_aluno_id, v_op.primeira_matricula_id,
        v_op.primeiro_pagamento_id, null::text, v_op.nome_grupo,
        v_op.whatsapp_group_jid;
      return;
    end if;
  end if;

  -- Escolhe um aluno com matricula ativa, pagamento aprovado, telefone e
  -- periodo contratado ainda valido a partir do inicio oficial da turma.
  select
    m.aluno_id,
    m.id as matricula_id,
    pg.id as pagamento_id,
    a.telefone
  into v_aluno
  from public.matriculas m
  join public.alunos a on a.id = m.aluno_id
  join public.pagamentos pg
    on pg.matricula_id = m.id
   and pg.aluno_id = m.aluno_id
   and pg.status = 'aprovado'
  join public.produtos pr
    on pr.id = coalesce(m.produto_id, pg.produto_id)
  join public.turmas t on t.id = m.turma_id
  join pg_catalog.pg_timezone_names tz on tz.name = t.fuso_horario
  where m.turma_id = p_turma_id
    and m.status = 'ativa'
    and t.inicio_em is not null
    and t.status in ('planejada', 'ativa')
    and nullif(pg_catalog.btrim(a.telefone), '') is not null
    and pg_catalog.length(pg_catalog.regexp_replace(a.telefone, '[^0-9]', '', 'g')) between 10 and 15
    and coalesce(nullif(pg.duracao_dias_contratada, 0), pr.duracao_dias, 0) > 0
    and (
      (
        (t.inicio_em at time zone t.fuso_horario)
        + pg_catalog.make_interval(
            days => coalesce(nullif(pg.duracao_dias_contratada, 0), pr.duracao_dias)
          )
      ) at time zone t.fuso_horario
    ) > pg_catalog.now()
  order by coalesce(pg.pago_em, pg.created_at), pg.created_at, m.created_at, m.id
  limit 1;

  if not found then
    return query select
      'aguardando_aluno'::text, null::uuid, null::uuid, null::timestamptz,
      null::uuid, null::uuid, null::uuid, null::text, v_nome, null::text;
    return;
  end if;

  v_token := pg_catalog.gen_random_uuid();
  v_expira := pg_catalog.now() + pg_catalog.make_interval(secs => p_lease_segundos);

  insert into public.operacoes_criacao_grupo_whatsapp (
    turma_id, nome_grupo, primeiro_aluno_id, primeira_matricula_id,
    primeiro_pagamento_id, status, worker_id, lease_token, lease_expires_at
  ) values (
    p_turma_id, v_nome, v_aluno.aluno_id, v_aluno.matricula_id,
    v_aluno.pagamento_id, 'processando', p_worker_id, v_token, v_expira
  )
  returning * into v_op;

  return query select
    'reserva_adquirida'::text, v_op.id, v_token, v_expira,
    v_aluno.aluno_id, v_aluno.matricula_id, v_aluno.pagamento_id,
    v_aluno.telefone, v_nome, null::text;
end;
$function$;

create or replace function public.validar_primeiro_aluno_criacao_grupo_whatsapp(
  p_operacao_id uuid,
  p_worker_id uuid,
  p_lease_token uuid
)
returns table(aluno_id uuid, telefone text, jid text)
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_op public.operacoes_criacao_grupo_whatsapp%rowtype;
  v_duracao integer;
begin
  select * into v_op
  from public.operacoes_criacao_grupo_whatsapp
  where id = p_operacao_id
  for update;

  if not found
     or v_op.status <> 'processando'
     or v_op.worker_id is distinct from p_worker_id
     or v_op.lease_token is distinct from p_lease_token
     or v_op.lease_expires_at is null
     or v_op.lease_expires_at <= pg_catalog.now()
     or v_op.chamada_externa_iniciada_em is not null then
    raise exception 'Reserva de criacao invalida, expirada ou ja iniciada.';
  end if;

  return query
  select a.id, a.telefone,
    (case
      when pg_catalog.length(pg_catalog.regexp_replace(a.telefone, '[^0-9]', '', 'g')) in (10, 11)
        then '55' || pg_catalog.regexp_replace(a.telefone, '[^0-9]', '', 'g')
      else pg_catalog.regexp_replace(a.telefone, '[^0-9]', '', 'g')
    end) || '@s.whatsapp.net'
  from public.matriculas m
  join public.alunos a on a.id = m.aluno_id
  join public.pagamentos pg
    on pg.matricula_id = m.id
   and pg.aluno_id = m.aluno_id
   and pg.id = v_op.primeiro_pagamento_id
   and pg.status = 'aprovado'
  join public.produtos pr on pr.id = coalesce(m.produto_id, pg.produto_id)
  join public.turmas t on t.id = m.turma_id
  join pg_catalog.pg_timezone_names tz on tz.name = t.fuso_horario
  where m.id = v_op.primeira_matricula_id
    and m.aluno_id = v_op.primeiro_aluno_id
    and m.turma_id = v_op.turma_id
    and m.status = 'ativa'
    and t.inicio_em is not null
    and t.status in ('planejada', 'ativa')
    and nullif(pg_catalog.btrim(a.telefone), '') is not null
    and pg_catalog.length(pg_catalog.regexp_replace(a.telefone, '[^0-9]', '', 'g')) between 10 and 15
    and coalesce(nullif(pg.duracao_dias_contratada, 0), pr.duracao_dias, 0) > 0
    and (
      (
        (t.inicio_em at time zone t.fuso_horario)
        + pg_catalog.make_interval(
            days => coalesce(nullif(pg.duracao_dias_contratada, 0), pr.duracao_dias)
          )
      ) at time zone t.fuso_horario
    ) > pg_catalog.now();

  if not found then
    raise exception 'O primeiro aluno perdeu a elegibilidade antes da criacao do grupo.';
  end if;
end;
$function$;

create or replace function public.marcar_inicio_criacao_grupo_whatsapp(
  p_operacao_id uuid,
  p_worker_id uuid,
  p_lease_token uuid
)
returns boolean
language plpgsql
security definer
set search_path to ''
as $function$
begin
  update public.operacoes_criacao_grupo_whatsapp
  set chamada_externa_iniciada_em = coalesce(chamada_externa_iniciada_em, pg_catalog.now()),
      updated_at = pg_catalog.now()
  where id = p_operacao_id
    and status = 'processando'
    and worker_id = p_worker_id
    and lease_token = p_lease_token
    and lease_expires_at > pg_catalog.now();

  return found;
end;
$function$;

create or replace function public.registrar_grupo_criado_whatsapp(
  p_operacao_id uuid,
  p_worker_id uuid,
  p_lease_token uuid,
  p_whatsapp_group_jid text
)
returns boolean
language plpgsql
security definer
set search_path to ''
as $function$
begin
  if p_whatsapp_group_jid is null
     or p_whatsapp_group_jid !~ '^[[:alnum:]_.-]+@g[.]us$' then
    raise exception 'JID de grupo invalido.';
  end if;

  update public.operacoes_criacao_grupo_whatsapp
  set status = 'grupo_criado',
      whatsapp_group_jid = p_whatsapp_group_jid,
      updated_at = pg_catalog.now()
  where id = p_operacao_id
    and status = 'processando'
    and chamada_externa_iniciada_em is not null
    and worker_id = p_worker_id
    and lease_token = p_lease_token
    and lease_expires_at > pg_catalog.now();

  return found;
end;
$function$;

create or replace function public.marcar_falha_criacao_grupo_whatsapp(
  p_operacao_id uuid,
  p_worker_id uuid,
  p_lease_token uuid,
  p_motivo text
)
returns boolean
language plpgsql
security definer
set search_path to ''
as $function$
begin
  update public.operacoes_criacao_grupo_whatsapp
  set status = 'falha',
      ultimo_erro = pg_catalog.left(coalesce(p_motivo, 'Falha sem detalhe.'), 2000),
      worker_id = null, lease_token = null, lease_expires_at = null,
      updated_at = pg_catalog.now()
  where id = p_operacao_id
    and status = 'processando'
    and chamada_externa_iniciada_em is null
    and worker_id = p_worker_id
    and lease_token = p_lease_token
    and lease_expires_at > pg_catalog.now();

  return found;
end;
$function$;

create or replace function public.marcar_indeterminada_criacao_grupo_whatsapp(
  p_operacao_id uuid,
  p_worker_id uuid,
  p_lease_token uuid,
  p_motivo text,
  p_whatsapp_group_jid text default null
)
returns boolean
language plpgsql
security definer
set search_path to ''
as $function$
begin
  if p_whatsapp_group_jid is not null
     and p_whatsapp_group_jid !~ '^[[:alnum:]_.-]+@g[.]us$' then
    raise exception 'JID de grupo invalido.';
  end if;

  update public.operacoes_criacao_grupo_whatsapp
  set status = 'indeterminada',
      whatsapp_group_jid = coalesce(p_whatsapp_group_jid, whatsapp_group_jid),
      ultimo_erro = pg_catalog.left(coalesce(p_motivo, 'Resultado externo indeterminado.'), 2000),
      worker_id = null, lease_token = null, lease_expires_at = null,
      updated_at = pg_catalog.now()
  where id = p_operacao_id
    and status in ('processando', 'grupo_criado')
    and chamada_externa_iniciada_em is not null
    and worker_id = p_worker_id
    and lease_token = p_lease_token;

  return found;
end;
$function$;

create or replace function public.confirmar_criacao_grupo_whatsapp(
  p_operacao_id uuid,
  p_worker_id uuid,
  p_lease_token uuid,
  p_resultado jsonb
)
returns uuid
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_op public.operacoes_criacao_grupo_whatsapp%rowtype;
  v_grupo_id uuid;
  v_aluno record;
begin
  select * into v_op
  from public.operacoes_criacao_grupo_whatsapp
  where id = p_operacao_id
  for update;

  if not found
     or v_op.status <> 'grupo_criado'
     or v_op.worker_id is distinct from p_worker_id
     or v_op.lease_token is distinct from p_lease_token
     or v_op.lease_expires_at is null
     or v_op.lease_expires_at <= pg_catalog.now() then
    raise exception 'Operacao de criacao sem lease valido.';
  end if;

  if p_resultado is null
     or pg_catalog.jsonb_typeof(p_resultado) <> 'object'
     or coalesce((p_resultado->>'consulta_conclusiva')::boolean, false) is not true
     or coalesce((p_resultado->>'participante_inicial_confirmado')::boolean, false) is not true
     or p_resultado->>'grupo_jid' is distinct from v_op.whatsapp_group_jid
     or p_resultado->>'aluno_id' is distinct from v_op.primeiro_aluno_id::text then
    raise exception 'A confirmacao exige consulta conclusiva do grupo e presenca do primeiro aluno.';
  end if;

  -- Revalida o primeiro aluno no momento da confirmacao: pagamento, matricula,
  -- turma e validade ainda precisam estar elegiveis depois da chamada externa.
  if not exists (
    select 1
    from public.matriculas m
    join public.alunos a on a.id = m.aluno_id
    join public.pagamentos pg
      on pg.id = v_op.primeiro_pagamento_id
     and pg.matricula_id = m.id
     and pg.aluno_id = m.aluno_id
     and pg.status = 'aprovado'
    join public.produtos pr on pr.id = coalesce(m.produto_id, pg.produto_id)
    join public.turmas t on t.id = m.turma_id
    where m.id = v_op.primeira_matricula_id
      and m.aluno_id = v_op.primeiro_aluno_id
      and m.turma_id = v_op.turma_id
      and m.status = 'ativa'
      and t.inicio_em is not null
      and t.status in ('planejada', 'ativa')
      and nullif(pg_catalog.btrim(a.telefone), '') is not null
      and pg_catalog.length(pg_catalog.regexp_replace(a.telefone, '[^0-9]', '', 'g')) between 10 and 15
      and coalesce(nullif(pg.duracao_dias_contratada, 0), pr.duracao_dias, 0) > 0
      and (
        (
          (t.inicio_em at time zone t.fuso_horario)
          + pg_catalog.make_interval(
              days => coalesce(nullif(pg.duracao_dias_contratada, 0), pr.duracao_dias)
            )
        ) at time zone t.fuso_horario
      ) > pg_catalog.now()
  ) then
    raise exception 'Primeiro aluno nao possui mais elegibilidade para confirmacao da criacao.';
  end if;

  -- A criacao so chega aqui depois de consulta conclusiva que comprova
  -- a presenca do primeiro aluno. A autorizacao operacional e concedida
  -- nesta mesma transacao para evitar bloquear a fila que confirmara o acesso.
  insert into public.grupos_whatsapp (
    turma_id, nome, whatsapp_group_id, ativo, autorizado,
    disponivel_no_whatsapp, modo_operacao, autorizado_em, ultima_verificacao_em
  ) values (
    null, v_op.nome_grupo, v_op.whatsapp_group_jid, true, true,
    true, 'operacao_controlada', pg_catalog.now(), pg_catalog.now()
  )
  on conflict (whatsapp_group_id) where whatsapp_group_id is not null
  do nothing
  returning id into v_grupo_id;

  if v_grupo_id is null then
    select g.id into v_grupo_id
    from public.grupos_whatsapp g
    where g.whatsapp_group_id = v_op.whatsapp_group_jid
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
    where tg.turma_id = v_op.turma_id and tg.ativo = true
      and tg.grupo_whatsapp_id <> v_grupo_id
  ) then
    raise exception 'A turma ja possui outro grupo ativo.';
  end if;

  insert into public.turmas_grupos_whatsapp (turma_id, grupo_whatsapp_id, ativo)
  values (v_op.turma_id, v_grupo_id, true)
  on conflict (turma_id, grupo_whatsapp_id)
  do update set ativo = true, updated_at = pg_catalog.now();

  -- Cria a fila de inclusao para todos os alunos elegiveis. O primeiro ja
  -- esta fisicamente no grupo; o worker normal confirmara sua presenca e
  -- concedera o periodo. Os demais serao incluidos pelo mesmo worker.
  for v_aluno in
    select distinct on (m.aluno_id)
      m.aluno_id, m.id as matricula_id, pg.id as pagamento_id
    from public.matriculas m
    join public.alunos a on a.id = m.aluno_id
    join public.pagamentos pg
      on pg.matricula_id = m.id
     and pg.aluno_id = m.aluno_id
     and pg.status = 'aprovado'
    join public.produtos pr
      on pr.id = coalesce(m.produto_id, pg.produto_id)
    join public.turmas t on t.id = m.turma_id
    join pg_catalog.pg_timezone_names tz on tz.name = t.fuso_horario
    where m.turma_id = v_op.turma_id
      and m.status = 'ativa'
      and t.inicio_em is not null
      and t.status in ('planejada', 'ativa')
      and nullif(pg_catalog.btrim(a.telefone), '') is not null
      and pg_catalog.length(pg_catalog.regexp_replace(a.telefone, '[^0-9]', '', 'g')) between 10 and 15
      and coalesce(nullif(pg.duracao_dias_contratada, 0), pr.duracao_dias, 0) > 0
      and (
        (
          (t.inicio_em at time zone t.fuso_horario)
          + pg_catalog.make_interval(
              days => coalesce(nullif(pg.duracao_dias_contratada, 0), pr.duracao_dias)
            )
        ) at time zone t.fuso_horario
      ) > pg_catalog.now()
    order by m.aluno_id, coalesce(pg.pago_em, pg.created_at) desc, pg.created_at desc
  loop
    insert into public.participacoes_grupo (aluno_id, grupo_id, status)
    values (v_aluno.aluno_id, v_grupo_id, 'pendente')
    on conflict (aluno_id, grupo_id) do nothing;

    insert into public.operacoes_grupo_whatsapp (
      pagamento_id, matricula_id, aluno_id, grupo_id,
      acao, status, tipo_concessao
    ) values (
      v_aluno.pagamento_id, v_aluno.matricula_id, v_aluno.aluno_id, v_grupo_id,
      'adicionar', 'pendente', 'primeira_concessao'
    )
    on conflict (pagamento_id, grupo_id, acao) do nothing;
  end loop;

  update public.operacoes_criacao_grupo_whatsapp
  set status = 'concluida',
      grupo_whatsapp_id = v_grupo_id,
      resultado = coalesce(v_op.resultado, '{}'::jsonb)
        || pg_catalog.jsonb_build_object('confirmacao', p_resultado),
      worker_id = null, lease_token = null, lease_expires_at = null,
      concluido_em = pg_catalog.now(), updated_at = pg_catalog.now(),
      ultimo_erro = null
  where id = v_op.id;

  return v_grupo_id;
end;
$function$;

-- Reconcilia uma operacao cujo resultado externo ficou incerto. Uma nova
-- tentativa so e liberada quando uma consulta conclusiva prova que o grupo
-- nao existe. Se existir, exige JID e presenca do primeiro aluno.
create or replace function public.reconciliar_criacao_grupo_whatsapp(
  p_operacao_id uuid,
  p_grupo_encontrado boolean,
  p_whatsapp_group_jid text,
  p_resultado jsonb
)
returns text
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_op public.operacoes_criacao_grupo_whatsapp%rowtype;
  v_worker uuid := pg_catalog.gen_random_uuid();
  v_token uuid := pg_catalog.gen_random_uuid();
  v_grupo_id uuid;
begin
  if p_grupo_encontrado is null
     or p_resultado is null
     or pg_catalog.jsonb_typeof(p_resultado) <> 'object'
     or coalesce((p_resultado->>'consulta_conclusiva')::boolean, false) is not true
     or coalesce((p_resultado->>'grupo_encontrado')::boolean, false) is distinct from p_grupo_encontrado then
    raise exception 'A reconciliacao exige consulta conclusiva e resultado coerente.';
  end if;

  select * into v_op
  from public.operacoes_criacao_grupo_whatsapp
  where id = p_operacao_id;

  if not found or v_op.status <> 'indeterminada' then
    raise exception 'Somente criacoes indeterminadas podem ser reconciliadas.';
  end if;

  -- Mantem a mesma ordem de locks da reserva: turma primeiro, operacao depois.
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(v_op.turma_id::text, 0)
  );

  select * into v_op
  from public.operacoes_criacao_grupo_whatsapp
  where id = p_operacao_id
  for update;

  if not found or v_op.status <> 'indeterminada' then
    raise exception 'A operacao deixou de estar indeterminada durante a reconciliacao.';
  end if;

  if not p_grupo_encontrado then
    update public.operacoes_criacao_grupo_whatsapp
    set status = 'falha',
        chamada_externa_iniciada_em = null,
        whatsapp_group_jid = null,
        resultado = coalesce(resultado, '{}'::jsonb)
          || pg_catalog.jsonb_build_object('reconciliacao', p_resultado),
        ultimo_erro = 'Consulta conclusiva confirmou que o grupo nao foi criado; nova tentativa permitida.',
        updated_at = pg_catalog.now()
    where id = p_operacao_id;

    return 'falha_reconciliada_sem_grupo';
  end if;

  if p_whatsapp_group_jid is null
     or p_whatsapp_group_jid !~ '^[[:alnum:]_.-]+@g[.]us$'
     or p_resultado->>'grupo_jid' is distinct from p_whatsapp_group_jid
     or coalesce((p_resultado->>'participante_inicial_confirmado')::boolean, false) is not true
     or p_resultado->>'aluno_id' is distinct from v_op.primeiro_aluno_id::text then
    raise exception 'Grupo encontrado, mas JID ou presenca do primeiro aluno nao foram comprovados.';
  end if;

  update public.operacoes_criacao_grupo_whatsapp
  set status = 'grupo_criado',
      whatsapp_group_jid = p_whatsapp_group_jid,
      worker_id = v_worker,
      lease_token = v_token,
      lease_expires_at = pg_catalog.now() + interval '2 minutes',
      resultado = coalesce(resultado, '{}'::jsonb)
        || pg_catalog.jsonb_build_object('reconciliacao', p_resultado),
      updated_at = pg_catalog.now()
  where id = p_operacao_id;

  v_grupo_id := public.confirmar_criacao_grupo_whatsapp(
    p_operacao_id,
    v_worker,
    v_token,
    p_resultado
  );

  return 'grupo_confirmado:' || v_grupo_id::text;
end;
$function$;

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
    where pa.aluno_id = new.aluno_id
      and pa.status in ('ativo','agendado')
      and pa.termina_em > pg_catalog.now()
      and exists (
        select 1
        from public.turmas_grupos_whatsapp tg
        join public.turmas t on t.id = tg.turma_id
        where tg.grupo_whatsapp_id = pa.grupo_id
          and tg.ativo = true
          and (v_produto.turma_id is null or t.id = v_produto.turma_id)
          and (v_produto.curso_id is null or t.curso_id = v_produto.curso_id)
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
      (
        select t.fuso_horario
        from public.turmas_grupos_whatsapp tg
        join public.turmas t on t.id = tg.turma_id
        join public.produtos pr on pr.id = v_pg.produto_id
        where tg.grupo_whatsapp_id = v_op.grupo_id
          and tg.ativo = true
          and (pr.turma_id is null or pr.turma_id = tg.turma_id)
          and (pr.curso_id is null or pr.curso_id = t.curso_id)
        order by tg.created_at, tg.id
        limit 1
      ),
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

revoke all on function public.reservar_criacao_grupo_whatsapp(uuid,uuid,integer)
  from public, anon, authenticated;
revoke all on function public.validar_primeiro_aluno_criacao_grupo_whatsapp(uuid,uuid,uuid)
  from public, anon, authenticated;
revoke all on function public.marcar_inicio_criacao_grupo_whatsapp(uuid,uuid,uuid)
  from public, anon, authenticated;
revoke all on function public.registrar_grupo_criado_whatsapp(uuid,uuid,uuid,text)
  from public, anon, authenticated;
revoke all on function public.marcar_falha_criacao_grupo_whatsapp(uuid,uuid,uuid,text)
  from public, anon, authenticated;
revoke all on function public.marcar_indeterminada_criacao_grupo_whatsapp(uuid,uuid,uuid,text,text)
  from public, anon, authenticated;
revoke all on function public.confirmar_criacao_grupo_whatsapp(uuid,uuid,uuid,jsonb)
  from public, anon, authenticated;
revoke all on function public.reconciliar_criacao_grupo_whatsapp(uuid,boolean,text,jsonb)
  from public, anon, authenticated;

grant execute on function public.reservar_criacao_grupo_whatsapp(uuid,uuid,integer) to service_role;
grant execute on function public.validar_primeiro_aluno_criacao_grupo_whatsapp(uuid,uuid,uuid) to service_role;
grant execute on function public.marcar_inicio_criacao_grupo_whatsapp(uuid,uuid,uuid) to service_role;
grant execute on function public.registrar_grupo_criado_whatsapp(uuid,uuid,uuid,text) to service_role;
grant execute on function public.marcar_falha_criacao_grupo_whatsapp(uuid,uuid,uuid,text) to service_role;
grant execute on function public.marcar_indeterminada_criacao_grupo_whatsapp(uuid,uuid,uuid,text,text) to service_role;
grant execute on function public.confirmar_criacao_grupo_whatsapp(uuid,uuid,uuid,jsonb) to service_role;
grant execute on function public.reconciliar_criacao_grupo_whatsapp(uuid,boolean,text,jsonb) to service_role;

commit;
