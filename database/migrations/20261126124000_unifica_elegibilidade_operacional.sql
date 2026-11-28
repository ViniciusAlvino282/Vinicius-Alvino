begin;

alter table public.operacoes_criacao_grupo_whatsapp
  add column primeiro_jid_planejado text;

-- Identificação conservadora para telefones cadastrados. Um número nacional
-- curto sem '+' não fornece evidência suficiente do DDI.
create function public.pn_cadastrado_elegivel(p_telefone text)
returns text language sql immutable set search_path = '' as $$
  select case when txt ~ '^[+]?[0-9() .-]+$'
    and digitos ~ '^[1-9][0-9]{7,14}$'
    and (txt like '+%' or length(digitos) >= 12)
    then digitos || '@s.whatsapp.net' end
  from (select btrim(p_telefone) as txt, regexp_replace(p_telefone,'[^0-9]','','g') as digitos) p
$$;

-- O núcleo acadêmico, comercial e temporal não exige grupo nem identidade
-- WhatsApp. Os consumidores aplicam os filtros operacionais do seu contrato.
create function public.elegibilidade_primeira_concessao(p_turma uuid)
returns table(aluno_id uuid,matricula_id uuid,pagamento_id uuid,grupo_contratado uuid,
  telefone text,pago_em timestamptz,inicio_em timestamptz,fuso_horario text,duracao_dias integer)
language sql stable set search_path = '' as $$
  select a.id,m.id,pg.id,pg.grupo_id,a.telefone,coalesce(pg.pago_em,pg.created_at),
    t.inicio_em,t.fuso_horario,d.dias
  from public.turmas t
  join public.matriculas m on m.turma_id=t.id and m.curso_id=t.curso_id and m.status='ativa'
  join public.alunos a on a.id=m.aluno_id
  join public.pagamentos pg on pg.matricula_id=m.id and pg.aluno_id=a.id and pg.status='aprovado'
  join public.produtos pr on pr.id=coalesce(m.produto_id,pg.produto_id)
    and pr.tipo='matricula_turma'
    and (pg.produto_id is null or pg.produto_id=pr.id)
    and (pr.turma_id is null or pr.turma_id=t.id)
    and (pr.curso_id is null or pr.curso_id=t.curso_id)
  join pg_catalog.pg_timezone_names tz on tz.name=t.fuso_horario
  cross join lateral (select coalesce(nullif(pg.duracao_dias_contratada,0),pr.duracao_dias,0) as dias) d
  where t.id=p_turma and t.status in ('planejada','ativa') and t.inicio_em is not null
    and d.dias>0
    and (((t.inicio_em at time zone t.fuso_horario)+make_interval(days=>d.dias))
       at time zone t.fuso_horario)>statement_timestamp()
$$;

create or replace function public.elegiveis_criacao_grupo_multipla(p_turma uuid)
returns table(aluno_id uuid,matricula_id uuid,pagamento_id uuid,jid text,pago_em timestamptz)
language sql stable set search_path = '' as $$
  with candidatos as materialized (
    select e.*,public.pn_cadastrado_elegivel(e.telefone) as jid
    from public.elegibilidade_primeira_concessao(p_turma) e where e.grupo_contratado is null
  )
  select c.aluno_id,c.matricula_id,c.pagamento_id,c.jid,c.pago_em
  from candidatos c where c.jid is not null and not exists (
    select 1 from candidatos outro where outro.jid=c.jid and outro.aluno_id<>c.aluno_id
  )
$$;

create function public.primeira_concessao_operacional(p_operacao public.operacoes_grupo_whatsapp)
returns table(inicio_em timestamptz,fuso_horario text,duracao_dias integer)
language sql stable set search_path = '' as $$
  select e.inicio_em,e.fuso_horario,e.duracao_dias
  from public.matriculas m
  join public.turmas_grupos_whatsapp tg on tg.turma_id=m.turma_id and tg.ativo
  join public.grupos_whatsapp g on g.id=tg.grupo_whatsapp_id and g.ativo and g.autorizado
    and g.disponivel_no_whatsapp and g.modo_operacao='operacao_controlada'
    and right(g.whatsapp_group_id,5)='@g.us'
  cross join lateral public.elegibilidade_primeira_concessao(m.turma_id) e
  where p_operacao.tipo_concessao='primeira_concessao' and p_operacao.acao='adicionar'
    and m.id=p_operacao.matricula_id and g.id=p_operacao.grupo_id
    and (e.aluno_id,e.matricula_id,e.pagamento_id)=(p_operacao.aluno_id,p_operacao.matricula_id,p_operacao.pagamento_id)
    and (e.grupo_contratado is null or e.grupo_contratado=g.id)
    and public.pn_cadastrado_elegivel(e.telefone) is not null
    and not exists (
      select 1 from public.elegibilidade_primeira_concessao(m.turma_id) outro
      where outro.aluno_id<>e.aluno_id and (outro.grupo_contratado is null or outro.grupo_contratado=g.id)
        and public.pn_cadastrado_elegivel(outro.telefone)=public.pn_cadastrado_elegivel(e.telefone)
    )
$$;
revoke all on function public.pn_cadastrado_elegivel(text),
  public.elegibilidade_primeira_concessao(uuid),
  public.primeira_concessao_operacional(public.operacoes_grupo_whatsapp)
  from public,anon,authenticated,service_role;

create function public.validar_primeira_concessao_antes_mutacao_whatsapp(p_operacao_id uuid,p_worker_id uuid,p_lease_token uuid,p_jid text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  op public.operacoes_grupo_whatsapp%rowtype;
begin
  select * into strict op from public.operacoes_grupo_whatsapp where id=p_operacao_id;
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(op.aluno_id::text||':'||op.grupo_id::text,0));
  select * into strict op from public.operacoes_grupo_whatsapp where id=p_operacao_id for update;
  if op.status<>'processando' or op.tipo_concessao<>'primeira_concessao' or op.acao<>'adicionar'
    or p_worker_id is null or p_lease_token is null
    or op.worker_id is distinct from p_worker_id or op.lease_token is distinct from p_lease_token
    or op.lease_expires_at is null or op.lease_expires_at<=clock_timestamp() then
    return '{"autorizada":false,"motivo":"lease_ou_operacao_invalida"}';
  end if;
  if p_jid is distinct from (select public.pn_cadastrado_elegivel(a.telefone)
      from public.alunos a where a.id=op.aluno_id)
     or not exists(select 1 from public.primeira_concessao_operacional(op)) or exists (
    select 1 from public.operacoes_grupo_whatsapp r where r.aluno_id=op.aluno_id and r.grupo_id=op.grupo_id
      and r.acao='remover' and r.status in ('processando','indeterminada')
  ) then return '{"autorizada":false,"motivo":"primeira_concessao_inelegivel"}'; end if;
  return '{"autorizada":true}';
end $$;
revoke all on function public.validar_primeira_concessao_antes_mutacao_whatsapp(uuid,uuid,uuid,text) from public,anon,authenticated;
grant execute on function public.validar_primeira_concessao_antes_mutacao_whatsapp(uuid,uuid,uuid,text) to service_role;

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

  select c.aluno_id,c.matricula_id,c.pagamento_id,c.jid,a.telefone into v_aluno
  from (
    select distinct on (e.aluno_id) e.*
    from public.elegiveis_criacao_grupo_multipla(p_turma_id) e
    order by e.aluno_id,e.pago_em,e.matricula_id,e.pagamento_id
  ) c
  join public.alunos a on a.id=c.aluno_id
  order by c.pago_em,c.aluno_id,c.pagamento_id limit 1;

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
    primeiro_pagamento_id, status, worker_id, lease_token, lease_expires_at, primeiro_jid_planejado
  ) values (
    p_turma_id, v_nome, v_aluno.aluno_id, v_aluno.matricula_id,
    v_aluno.pagamento_id, 'processando', p_worker_id, v_token, v_expira, v_aluno.jid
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
  select e.aluno_id,a.telefone,e.jid
  from public.elegiveis_criacao_grupo_multipla(v_op.turma_id) e
  join public.alunos a on a.id=e.aluno_id
  where (e.aluno_id,e.matricula_id,e.pagamento_id,e.jid)=
    (v_op.primeiro_aluno_id,v_op.primeira_matricula_id,v_op.primeiro_pagamento_id,v_op.primeiro_jid_planejado);

  if not found then
    raise exception 'O primeiro aluno perdeu a elegibilidade antes da criacao do grupo.';
  end if;
end;
$function$;

create function public.revalidar_jid_criacao_individual()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if old.chamada_externa_iniciada_em is null and new.chamada_externa_iniciada_em is not null
     and not exists (select 1 from public.participantes_criacao_grupo_whatsapp p where p.operacao_criacao_id=old.id)
     and not exists (
       select 1 from public.elegiveis_criacao_grupo_multipla(old.turma_id) e
       where (e.aluno_id,e.matricula_id,e.pagamento_id,e.jid)=
         (old.primeiro_aluno_id,old.primeira_matricula_id,old.primeiro_pagamento_id,old.primeiro_jid_planejado)
     ) then raise exception 'Primeiro aluno perdeu elegibilidade ou mudou de PN antes do inicio.'; end if;
  return new;
end $$;
revoke all on function public.revalidar_jid_criacao_individual() from public,anon,authenticated,service_role;
create trigger revalidar_jid_criacao_individual before update of chamada_externa_iniciada_em
on public.operacoes_criacao_grupo_whatsapp for each row execute function public.revalidar_jid_criacao_individual();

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
     or p_resultado->>'aluno_id' is distinct from v_op.primeiro_aluno_id::text
     or v_op.primeiro_jid_planejado is null
     or p_resultado->>'participante_jid_planejado' is distinct from v_op.primeiro_jid_planejado
     or not coalesce(
       p_resultado->'bot'->>'papel' in ('admin','superadmin') and
       case p_resultado->>'addressing_mode'
         when 'pn' then p_resultado->'bot'->>'jid' ~ '^[1-9][0-9]{7,14}@s[.]whatsapp[.]net$'
           and p_resultado->'bot'->>'jid' <> v_op.primeiro_jid_planejado
         when 'lid' then p_resultado->'bot'->>'jid' ~ '^[0-9]+@lid$'
         else false end, false) then
    raise exception 'A confirmacao exige consulta conclusiva do grupo e presenca do primeiro aluno.';
  end if;

  if not exists (
    select 1 from public.elegiveis_criacao_grupo_multipla(v_op.turma_id) e
    where (e.aluno_id,e.matricula_id,e.pagamento_id,e.jid)=
      (v_op.primeiro_aluno_id,v_op.primeira_matricula_id,v_op.primeiro_pagamento_id,v_op.primeiro_jid_planejado)
  ) then raise exception 'Primeiro aluno perdeu a elegibilidade antes da confirmacao.'; end if;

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
    select distinct on (e.aluno_id) e.aluno_id,e.matricula_id,e.pagamento_id
    from public.elegiveis_criacao_grupo_multipla(v_op.turma_id) e
    order by e.aluno_id,e.pago_em desc,e.pagamento_id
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

commit;
