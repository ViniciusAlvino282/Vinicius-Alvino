begin;

create table public.participantes_criacao_grupo_whatsapp (
  operacao_criacao_id uuid not null references public.operacoes_criacao_grupo_whatsapp(id) on delete restrict,
  aluno_id uuid not null references public.alunos(id) on delete restrict,
  matricula_id uuid not null references public.matriculas(id) on delete restrict,
  pagamento_id uuid not null references public.pagamentos(id) on delete restrict,
  ordem integer not null check (ordem between 1 and 5),
  jid_planejado text not null check (jid_planejado ~ '^[1-9][0-9]{7,14}@s[.]whatsapp[.]net$'),
  status text not null default 'reservado' check (status in ('reservado','presente','ausente','inconclusivo')),
  created_at timestamptz not null default pg_catalog.now(),
  primary key (operacao_criacao_id, aluno_id),
  unique (operacao_criacao_id, jid_planejado),
  unique (operacao_criacao_id, ordem)
);
alter table public.participantes_criacao_grupo_whatsapp enable row level security;
revoke all on table public.participantes_criacao_grupo_whatsapp from public, anon, authenticated, service_role;

-- Retorna todas as concessoes elegiveis. Um PN inicial exige formato internacional
-- explicito (+...) ou pelo menos 12 digitos sem prefixo de discagem.
create function public.elegiveis_criacao_grupo_multipla(p_turma uuid)
returns table(aluno_id uuid, matricula_id uuid, pagamento_id uuid, jid text, pago_em timestamptz)
language sql stable set search_path = '' as $$
  select a.id, m.id, pg.id,
    case when pn.digitos ~ '^[1-9][0-9]{7,14}$'
       and (pg_catalog.btrim(a.telefone) like '+%' or pg_catalog.length(pn.digitos) >= 12)
       and pg_catalog.btrim(a.telefone) ~ '^[+]?[0-9() .-]+$'
      then pn.digitos || '@s.whatsapp.net' end,
    coalesce(pg.pago_em, pg.created_at)
  from public.matriculas m
  join public.alunos a on a.id = m.aluno_id
  join public.pagamentos pg on pg.matricula_id = m.id and pg.aluno_id = a.id and pg.status = 'aprovado'
  join public.produtos pr on pr.id = coalesce(m.produto_id, pg.produto_id)
  join public.turmas t on t.id = m.turma_id
  join pg_catalog.pg_timezone_names tz on tz.name = t.fuso_horario
  cross join lateral (select pg_catalog.regexp_replace(a.telefone, '[^0-9]', '', 'g') as digitos) pn
  where t.id = p_turma and t.status in ('planejada','ativa') and t.inicio_em is not null
    and m.status = 'ativa' and pg_catalog.length(pn.digitos) between 8 and 15
    and m.curso_id = t.curso_id and pr.tipo = 'matricula_turma'
    and (pr.turma_id is null or pr.turma_id = t.id)
    and (pr.curso_id is null or pr.curso_id = t.curso_id)
    and (pg.produto_id is null or pg.produto_id = pr.id)
    and coalesce(nullif(pg.duracao_dias_contratada, 0), pr.duracao_dias, 0) > 0
    and ((t.inicio_em at time zone t.fuso_horario) + pg_catalog.make_interval(
      days => coalesce(nullif(pg.duracao_dias_contratada, 0), pr.duracao_dias)
    )) at time zone t.fuso_horario > pg_catalog.now()
$$;
revoke all on function public.elegiveis_criacao_grupo_multipla(uuid) from public, anon, authenticated, service_role;

create function public.reservar_criacao_grupo_whatsapp_multipla(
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
  if r.status <> 'reserva_adquirida' then return pg_catalog.to_jsonb(r); end if;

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

-- Protege inclusive chamadas de clientes legados. A RPC de inicio existente
-- continua sendo a unica aquisicao do marcador de mutacao.
create function public.proteger_criacao_grupo_multipla()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if not exists (select 1 from public.participantes_criacao_grupo_whatsapp where operacao_criacao_id = old.id) then
    return new;
  end if;

  if old.chamada_externa_iniciada_em is null and new.chamada_externa_iniciada_em is not null
     and (old.lease_expires_at is null or old.lease_expires_at <= pg_catalog.clock_timestamp() or exists (
       select 1 from public.participantes_criacao_grupo_whatsapp p
       where p.operacao_criacao_id = old.id and not exists (
         select 1 from public.elegiveis_criacao_grupo_multipla(old.turma_id) e
         where (e.aluno_id, e.matricula_id, e.pagamento_id, e.jid) =
               (p.aluno_id, p.matricula_id, p.pagamento_id, p.jid_planejado)
       )
     )) then
    raise exception 'Um participante reservado perdeu elegibilidade, mudou de PN ou o lease expirou.';
  end if;

  if old.whatsapp_group_jid is not null and new.whatsapp_group_jid is distinct from old.whatsapp_group_jid then
    raise exception 'JID registrado da criacao multipla e imutavel.';
  end if;

  if new.status = 'concluida' and (new.resultado->'evidencias_criacao_multipla' is not distinct from
      old.resultado->'evidencias_criacao_multipla' or exists (
    select 1 from public.participantes_criacao_grupo_whatsapp
    where operacao_criacao_id = old.id and status not in ('presente','ausente')
  )) then
    raise exception 'Criacao multipla exige evidencia conclusiva por participante.';
  end if;

  if old.status = 'indeterminada' and (new.status = 'falha' or
      (new.status = 'grupo_criado' and (old.whatsapp_group_jid is null or
       pg_catalog.current_setting('magika.reconciliacao_multipla', true) is distinct from old.id::text))) then
    raise exception 'Criacao multipla indeterminada exige reconciliacao propria.';
  end if;
  return new;
end $$;
revoke all on function public.proteger_criacao_grupo_multipla() from public, anon, authenticated, service_role;
create trigger proteger_criacao_grupo_multipla
before update on public.operacoes_criacao_grupo_whatsapp
for each row execute function public.proteger_criacao_grupo_multipla();

create function public.confirmar_criacao_grupo_whatsapp_multipla(
  p_operacao_id uuid, p_worker_id uuid, p_lease_token uuid, p_resultado jsonb
) returns text language plpgsql security definer set search_path = '' as $$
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
begin
  select o.turma_id into strict turma from public.operacoes_criacao_grupo_whatsapp o where o.id = p_operacao_id;
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(turma::text, 0));
  select * into strict op from public.operacoes_criacao_grupo_whatsapp where id = p_operacao_id for update;

  if op.status in ('concluida', 'indeterminada') and op.resultado->'confirmacao_multipla' =
      pg_catalog.jsonb_build_object('worker', p_worker_id, 'lease', p_lease_token, 'evidencia', p_resultado) then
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
    select 1 from public.elegiveis_criacao_grupo_multipla(turma) e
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
        'confirmacao_multipla', pg_catalog.jsonb_build_object('worker', p_worker_id, 'lease', p_lease_token, 'evidencia', p_resultado)
      ),
      updated_at = pg_catalog.now()
    where id = op.id;
    return 'indeterminada';
  end if;

  if exists (select 1 from public.turmas_grupos_whatsapp where turma_id = turma and ativo) then
    raise exception 'A turma ja possui um grupo ativo.';
  end if;

  -- Um JID preexistente pode pertencer a outra turma. Nunca reutiliza implicitamente.
  insert into public.grupos_whatsapp (
    nome, whatsapp_group_id, ativo, autorizado, disponivel_no_whatsapp,
    modo_operacao, autorizado_em, ultima_verificacao_em
  ) values (
    op.nome_grupo, op.whatsapp_group_jid, true, true, true,
    'operacao_controlada', pg_catalog.now(), pg_catalog.now()
  ) returning id into grupo;

  insert into public.turmas_grupos_whatsapp (turma_id, grupo_whatsapp_id, ativo)
  values (turma, grupo, true);

  for item in
    select distinct on (e.aluno_id) e.aluno_id, e.matricula_id, e.pagamento_id,
      coalesce(p.status, 'ausente') as presenca
    from public.elegiveis_criacao_grupo_multipla(turma) e
    left join public.participantes_criacao_grupo_whatsapp p
      on p.operacao_criacao_id = op.id and p.aluno_id = e.aluno_id
    where p.aluno_id is not null or not exists (
      select 1 from public.participantes_criacao_grupo_whatsapp q
      where q.operacao_criacao_id = op.id and q.jid_planejado = e.jid
    )
    order by e.aluno_id, (e.pagamento_id is not distinct from p.pagamento_id) desc,
      e.pago_em desc, e.pagamento_id
  loop
    insert into public.participacoes_grupo (aluno_id, grupo_id, status)
    values (item.aluno_id, grupo, 'pendente')
    on conflict (aluno_id, grupo_id) do nothing;

    inclusao := null;
    insert into public.operacoes_grupo_whatsapp (
      pagamento_id, matricula_id, aluno_id, grupo_id, acao, status, tipo_concessao
    )
    select item.pagamento_id, item.matricula_id, item.aluno_id, grupo, 'adicionar', 'pendente', 'primeira_concessao'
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
      from public.reivindicar_inclusao_especifica_grupo_whatsapp(p_worker_id, inclusao, 240) r;
      perform public.confirmar_inclusao_grupo_whatsapp(inclusao, p_worker_id, token, null,
        '{"consulta_conclusiva":true,"consulta_whatsapp_confirmada":true,"membro_encontrado":true,"membro_ja_estava_no_grupo":true,"origem":"criacao_multipla"}'::jsonb);
    end if;
  end loop;

  update public.operacoes_criacao_grupo_whatsapp
  set status = 'concluida', grupo_whatsapp_id = grupo, worker_id = null, lease_token = null,
    lease_expires_at = null, concluido_em = pg_catalog.now(), updated_at = pg_catalog.now(), ultimo_erro = null,
    resultado = op.resultado || pg_catalog.jsonb_build_object(
      'evidencias_criacao_multipla', historico,
      'confirmacao_multipla', pg_catalog.jsonb_build_object('worker', p_worker_id, 'lease', p_lease_token, 'evidencia', p_resultado)
    )
  where id = op.id;
  return 'confirmado';
end $$;

-- Requer grupo positivamente identificado. Nao reenvia groupCreate.
create function public.reconciliar_criacao_grupo_whatsapp_multipla(p_operacao_id uuid, p_resultado jsonb)
returns text language plpgsql security definer set search_path = '' as $$
declare
  turma uuid;
  worker uuid := pg_catalog.gen_random_uuid();
  token uuid := pg_catalog.gen_random_uuid();
  grupo_jid text := p_resultado->>'grupo_jid';
begin
  if grupo_jid is null or grupo_jid !~ '^[A-Za-z0-9_.-]+@g[.]us$'
     or p_resultado->'consulta_conclusiva' is distinct from 'true'::jsonb
     or p_resultado->'grupo_encontrado' is distinct from 'true'::jsonb then
    raise exception 'Reconciliacao multipla exige identificacao conclusiva do grupo.';
  end if;
  select o.turma_id into strict turma from public.operacoes_criacao_grupo_whatsapp o where o.id = p_operacao_id;
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(turma::text, 0));
  perform pg_catalog.set_config('magika.reconciliacao_multipla', p_operacao_id::text, true);
  update public.operacoes_criacao_grupo_whatsapp o
  set status = 'grupo_criado', whatsapp_group_jid = grupo_jid, worker_id = worker,
    lease_token = token, lease_expires_at = pg_catalog.clock_timestamp() + interval '2 minutes'
  where o.id = p_operacao_id and o.status = 'indeterminada'
    and o.whatsapp_group_jid = grupo_jid
    and exists (select 1 from public.participantes_criacao_grupo_whatsapp p where p.operacao_criacao_id = o.id);
  if not found then raise exception 'Operacao multipla indeterminada ou JID registrado nao correspondem.'; end if;
  perform pg_catalog.set_config('magika.reconciliacao_multipla', '', true);
  return public.confirmar_criacao_grupo_whatsapp_multipla(p_operacao_id, worker, token, p_resultado);
end $$;
revoke all on function public.reconciliar_criacao_grupo_whatsapp_multipla(uuid,jsonb) from public, anon, authenticated;
grant execute on function public.reconciliar_criacao_grupo_whatsapp_multipla(uuid,jsonb) to service_role;

revoke all on function public.reservar_criacao_grupo_whatsapp_multipla(uuid,uuid,integer,integer) from public, anon, authenticated;
revoke all on function public.confirmar_criacao_grupo_whatsapp_multipla(uuid,uuid,uuid,jsonb) from public, anon, authenticated;
grant execute on function public.reservar_criacao_grupo_whatsapp_multipla(uuid,uuid,integer,integer) to service_role;
grant execute on function public.confirmar_criacao_grupo_whatsapp_multipla(uuid,uuid,uuid,jsonb) to service_role;
commit;
