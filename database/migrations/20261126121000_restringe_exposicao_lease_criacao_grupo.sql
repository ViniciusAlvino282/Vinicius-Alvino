begin;

-- Preserva assinaturas e permissoes. O token so sai na aquisicao efetiva.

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
        v_op.status, v_op.id, null::uuid, v_op.lease_expires_at,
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

create or replace function public.reservar_criacao_grupo_whatsapp_multipla(
  p_turma_id uuid, p_worker_id uuid, p_lease_segundos integer, p_max_participantes integer
) returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  r record;
  lista jsonb;
  primeiro record;
begin
  if p_max_participantes is null or p_max_participantes not between 2 and 5 then
    raise exception 'O limite da reserva multipla deve estar entre 2 e 5.';
  end if;

  -- A RPC legada detem o advisory lock da turma durante toda esta transacao.
  select * into strict r from public.reservar_criacao_grupo_whatsapp(p_turma_id, p_worker_id, p_lease_segundos);
  if r.status is distinct from 'reserva_adquirida' then
    return pg_catalog.to_jsonb(r) || pg_catalog.jsonb_build_object('lease_token', null);
  end if;

  with por_aluno as (
    select distinct on (e.aluno_id) e.*
    from public.elegiveis_criacao_grupo_multipla(p_turma_id) e
    where e.jid is not null and not exists (
      select 1 from public.elegiveis_criacao_grupo_multipla(p_turma_id) conflito
      where conflito.jid = e.jid and conflito.aluno_id <> e.aluno_id
    )
    order by e.aluno_id, e.pago_em, e.matricula_id, e.pagamento_id
  ), por_jid as (
    select distinct on (e.jid) e.* from por_aluno e
    order by e.jid, e.pago_em, e.aluno_id, e.pagamento_id
  ), selecionados as (
    select e.* from por_jid e
    order by e.pago_em, e.aluno_id, e.pagamento_id
    limit p_max_participantes
  )
  insert into public.participantes_criacao_grupo_whatsapp (
    operacao_criacao_id, aluno_id, matricula_id, pagamento_id, ordem, jid_planejado
  )
  select r.operacao_id, e.aluno_id, e.matricula_id, e.pagamento_id,
    pg_catalog.row_number() over (order by e.pago_em, e.aluno_id, e.pagamento_id), e.jid
  from selecionados e;

  select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object('aluno_id', p.aluno_id, 'jid', p.jid_planejado) order by p.ordem)
  into lista from public.participantes_criacao_grupo_whatsapp p where p.operacao_criacao_id = r.operacao_id;

  if lista is null then
    perform public.marcar_falha_criacao_grupo_whatsapp(r.operacao_id, p_worker_id, r.lease_token, 'Nenhum telefone em formato internacional elegivel.');
    return pg_catalog.jsonb_build_object('status', 'aguardando_aluno');
  end if;
  select p.aluno_id, p.matricula_id, p.pagamento_id, a.telefone into strict primeiro
  from public.participantes_criacao_grupo_whatsapp p join public.alunos a on a.id = p.aluno_id
  where p.operacao_criacao_id = r.operacao_id and p.ordem = 1;
  update public.operacoes_criacao_grupo_whatsapp
  set primeiro_aluno_id = primeiro.aluno_id, primeira_matricula_id = primeiro.matricula_id,
      primeiro_pagamento_id = primeiro.pagamento_id
  where id = r.operacao_id;
  return pg_catalog.to_jsonb(r) || pg_catalog.jsonb_build_object(
    'participantes', lista, 'primeiro_aluno_id', primeiro.aluno_id, 'telefone', primeiro.telefone
  );
end $$;

commit;
