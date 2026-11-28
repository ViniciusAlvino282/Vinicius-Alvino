begin;

alter table public.operacoes_criacao_grupo_whatsapp
  add column executor_integracao_lease_id uuid references auth.users(id),
  add constraint executor_lease_criacao_apenas_integracao check (
    executor_integracao_lease_id is null or execucao_integracao_id is not null
  );

CREATE OR REPLACE FUNCTION integracao_privada.elegibilidade_primeira_concessao(p_turma uuid, p_execucao_id uuid)
 RETURNS TABLE(aluno_id uuid, matricula_id uuid, pagamento_id uuid, grupo_contratado uuid, telefone text, pago_em timestamp with time zone, inicio_em timestamp with time zone, fuso_horario text, duracao_dias integer)
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  select a.id,m.id,pg.id,pg.grupo_id,a.telefone,coalesce(pg.pago_em,pg.created_at),
    t.inicio_em,t.fuso_horario,d.dias
  from public.turmas t
  join public.matriculas m on m.turma_id=t.id and m.curso_id=t.curso_id and m.status='ativa'
  join public.alunos a on a.id=m.aluno_id
  join public.pagamentos pg on pg.matricula_id=m.id and pg.aluno_id=a.id and pg.status='aprovado'
  join public.produtos pr on pr.id=coalesce(m.produto_id,pg.produto_id)
    and pr.execucao_integracao_id is not distinct from p_execucao_id and pr.tipo='matricula_turma'
    and (pg.produto_id is null or pg.produto_id=pr.id)
    and (pr.turma_id is null or pr.turma_id=t.id)
    and (pr.curso_id is null or pr.curso_id=t.curso_id)
  join pg_catalog.pg_timezone_names tz on tz.name=t.fuso_horario
  cross join lateral (select coalesce(nullif(pg.duracao_dias_contratada,0),pr.duracao_dias,0) as dias) d
  where t.execucao_integracao_id is not distinct from p_execucao_id and t.id=p_turma and t.status in ('planejada','ativa') and t.inicio_em is not null
    and d.dias>0
    and (((t.inicio_em at time zone t.fuso_horario)+make_interval(days=>d.dias))
       at time zone t.fuso_horario)>statement_timestamp()
$function$;

revoke all on function integracao_privada.elegibilidade_primeira_concessao(uuid,uuid) from public, anon, authenticated, service_role, magika_integracao;

CREATE OR REPLACE FUNCTION public.elegibilidade_primeira_concessao(p_turma uuid)
 RETURNS TABLE(aluno_id uuid, matricula_id uuid, pagamento_id uuid, grupo_contratado uuid, telefone text, pago_em timestamp with time zone, inicio_em timestamp with time zone, fuso_horario text, duracao_dias integer)
 LANGUAGE sql STABLE SET search_path TO ''
AS $function$
  select * from integracao_privada.elegibilidade_primeira_concessao(p_turma,null);
$function$;

CREATE OR REPLACE FUNCTION integracao_privada.elegiveis_criacao_grupo_multipla(p_turma uuid, p_execucao_id uuid)
 RETURNS TABLE(aluno_id uuid, matricula_id uuid, pagamento_id uuid, jid text, pago_em timestamp with time zone)
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  with candidatos as materialized (
    select e.*,public.pn_cadastrado_elegivel(e.telefone) as jid
    from integracao_privada.elegibilidade_primeira_concessao(p_turma,p_execucao_id) e where e.grupo_contratado is null
  )
  select c.aluno_id,c.matricula_id,c.pagamento_id,c.jid,c.pago_em
  from candidatos c where c.jid is not null and not exists (
    select 1 from candidatos outro where outro.jid=c.jid and outro.aluno_id<>c.aluno_id
  )
$function$;

revoke all on function integracao_privada.elegiveis_criacao_grupo_multipla(uuid,uuid) from public, anon, authenticated, service_role, magika_integracao;

CREATE OR REPLACE FUNCTION public.elegiveis_criacao_grupo_multipla(p_turma uuid)
 RETURNS TABLE(aluno_id uuid, matricula_id uuid, pagamento_id uuid, jid text, pago_em timestamp with time zone)
 LANGUAGE sql STABLE SET search_path TO ''
AS $function$
  select * from integracao_privada.elegiveis_criacao_grupo_multipla(p_turma,null);
$function$;

CREATE OR REPLACE FUNCTION integracao_privada.marcar_falha_criacao_grupo_whatsapp(p_operacao_id uuid, p_worker_id uuid, p_lease_token uuid, p_motivo text, p_execucao_id uuid, p_identidade uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  update public.operacoes_criacao_grupo_whatsapp
  set status = 'falha',
      ultimo_erro = pg_catalog.left(coalesce(p_motivo, 'Falha sem detalhe.'), 2000),
      worker_id = null, lease_token = null, lease_expires_at = null,
      updated_at = pg_catalog.now()
  where id = p_operacao_id and execucao_integracao_id is not distinct from p_execucao_id
    and executor_integracao_lease_id is not distinct from p_identidade
    and status = 'processando'
    and chamada_externa_iniciada_em is null
    and worker_id = p_worker_id
    and lease_token = p_lease_token
    and lease_expires_at > pg_catalog.now();

  return found;
end;
$function$;

revoke all on function integracao_privada.marcar_falha_criacao_grupo_whatsapp(uuid,uuid,uuid,text,uuid,uuid) from public, anon, authenticated, service_role, magika_integracao;

CREATE OR REPLACE FUNCTION public.marcar_falha_criacao_grupo_whatsapp(p_operacao_id uuid, p_worker_id uuid, p_lease_token uuid, p_motivo text)
 RETURNS boolean
 LANGUAGE sql SECURITY DEFINER SET search_path TO ''
AS $function$
  select integracao_privada.marcar_falha_criacao_grupo_whatsapp(p_operacao_id,p_worker_id,p_lease_token,p_motivo,null,null);
$function$;

CREATE OR REPLACE FUNCTION integracao_privada.reservar_criacao_grupo_whatsapp(p_turma_id uuid, p_worker_id uuid, p_lease_segundos integer, p_execucao_id uuid, p_identidade uuid)
 RETURNS TABLE(status text, operacao_id uuid, lease_token uuid, lease_expires_at timestamp with time zone, primeiro_aluno_id uuid, primeira_matricula_id uuid, primeiro_pagamento_id uuid, telefone text, nome_grupo text, whatsapp_group_jid text)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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

  if not exists (select 1 from public.turmas t where t.id = p_turma_id
    and t.execucao_integracao_id is not distinct from p_execucao_id) then
    raise exception 'Turma nao encontrada.';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(p_turma_id::text, 0)
  );

  select t.* into v_turma
  from public.turmas t
  where t.id = p_turma_id and t.execucao_integracao_id is not distinct from p_execucao_id
  for update;

  if not found then
    raise exception 'Turma nao encontrada.';
  end if;

  select c.* into v_curso
  from public.cursos c
  where c.id = v_turma.curso_id and c.execucao_integracao_id is not distinct from p_execucao_id;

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
  where tg.turma_id = p_turma_id and tg.execucao_integracao_id is not distinct from p_execucao_id
    and tg.ativo = true
    and g.ativo = true
  limit 1;

  if found then
    return;
  end if;

  select op.* into v_op
  from public.operacoes_criacao_grupo_whatsapp op
  where op.turma_id = p_turma_id and op.execucao_integracao_id is not distinct from p_execucao_id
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
        where id = v_op.id and execucao_integracao_id is not distinct from p_execucao_id;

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
      where id = v_op.id and execucao_integracao_id is not distinct from p_execucao_id;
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
    from integracao_privada.elegiveis_criacao_grupo_multipla(p_turma_id,p_execucao_id) e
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
    primeiro_pagamento_id, status, worker_id, lease_token, lease_expires_at, primeiro_jid_planejado,
    execucao_integracao_id, executor_integracao_lease_id
  ) values (
    p_turma_id, v_nome, v_aluno.aluno_id, v_aluno.matricula_id,
    v_aluno.pagamento_id, 'processando', p_worker_id, v_token, v_expira, v_aluno.jid,
    p_execucao_id, p_identidade
  )
  returning * into v_op;

  return query select
    'reserva_adquirida'::text, v_op.id, v_token, v_expira,
    v_aluno.aluno_id, v_aluno.matricula_id, v_aluno.pagamento_id,
    v_aluno.telefone, v_nome, null::text;
end;
$function$;

revoke all on function integracao_privada.reservar_criacao_grupo_whatsapp(uuid,uuid,integer,uuid,uuid) from public, anon, authenticated, service_role, magika_integracao;

CREATE OR REPLACE FUNCTION public.reservar_criacao_grupo_whatsapp(p_turma_id uuid, p_worker_id uuid, p_lease_segundos integer DEFAULT 240)
 RETURNS TABLE(status text, operacao_id uuid, lease_token uuid, lease_expires_at timestamp with time zone, primeiro_aluno_id uuid, primeira_matricula_id uuid, primeiro_pagamento_id uuid, telefone text, nome_grupo text, whatsapp_group_jid text)
 LANGUAGE sql SECURITY DEFINER SET search_path TO ''
AS $function$
  select * from integracao_privada.reservar_criacao_grupo_whatsapp(p_turma_id,p_worker_id,p_lease_segundos,null,null);
$function$;

CREATE FUNCTION public.reservar_criacao_grupo_whatsapp_integracao(p_execucao_id uuid, p_turma_id uuid, p_worker_id uuid, p_lease_segundos integer DEFAULT 240)
 RETURNS TABLE(status text, operacao_id uuid, lease_token uuid, lease_expires_at timestamp with time zone, primeiro_aluno_id uuid, primeira_matricula_id uuid, primeiro_pagamento_id uuid, telefone text, nome_grupo text, whatsapp_group_jid text)
 LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
begin
  perform integracao_privada.verificar_executor(p_execucao_id);
  return query select * from integracao_privada.reservar_criacao_grupo_whatsapp(p_turma_id,p_worker_id,p_lease_segundos,p_execucao_id,auth.uid());
end;
$function$;

revoke all on function public.reservar_criacao_grupo_whatsapp_integracao(uuid,uuid,uuid,integer) from public, anon, authenticated, service_role, magika_integracao;

grant execute on function public.reservar_criacao_grupo_whatsapp_integracao(uuid,uuid,uuid,integer) to magika_integracao;

CREATE OR REPLACE FUNCTION integracao_privada.reservar_criacao_grupo_whatsapp_multipla(p_turma_id uuid, p_worker_id uuid, p_lease_segundos integer, p_max_participantes integer, p_execucao_id uuid, p_identidade uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  r record;
  lista jsonb;
  primeiro record;
begin
  if p_max_participantes is null or p_max_participantes not between 2 and 5 then
    raise exception 'O limite da reserva multipla deve estar entre 2 e 5.';
  end if;

  -- O núcleo da reserva mantém o advisory lock da turma até o fim da transação.
  select * into strict r from integracao_privada.reservar_criacao_grupo_whatsapp(p_turma_id, p_worker_id, p_lease_segundos,p_execucao_id,p_identidade);
  if r.status is distinct from 'reserva_adquirida' then
    return pg_catalog.to_jsonb(r) || pg_catalog.jsonb_build_object('lease_token', null);
  end if;

  with por_aluno as (
    select distinct on (e.aluno_id) e.*
    from integracao_privada.elegiveis_criacao_grupo_multipla(p_turma_id,p_execucao_id) e
    where e.jid is not null and not exists (
      select 1 from integracao_privada.elegiveis_criacao_grupo_multipla(p_turma_id,p_execucao_id) conflito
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
    operacao_criacao_id, aluno_id, matricula_id, pagamento_id, ordem, jid_planejado, execucao_integracao_id
  )
  select r.operacao_id, e.aluno_id, e.matricula_id, e.pagamento_id,
    pg_catalog.row_number() over (order by e.pago_em, e.aluno_id, e.pagamento_id), e.jid, p_execucao_id
  from selecionados e;

  select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object('aluno_id', p.aluno_id, 'jid', p.jid_planejado) order by p.ordem)
  into lista from public.participantes_criacao_grupo_whatsapp p where p.operacao_criacao_id = r.operacao_id and p.execucao_integracao_id is not distinct from p_execucao_id;

  if lista is null then
    perform integracao_privada.marcar_falha_criacao_grupo_whatsapp(r.operacao_id, p_worker_id, r.lease_token, 'Nenhum telefone em formato internacional elegivel.',p_execucao_id,p_identidade);
    return pg_catalog.jsonb_build_object('status', 'aguardando_aluno');
  end if;
  select p.aluno_id, p.matricula_id, p.pagamento_id, a.telefone into strict primeiro
  from public.participantes_criacao_grupo_whatsapp p join public.alunos a on a.id = p.aluno_id
  where p.operacao_criacao_id = r.operacao_id and p.execucao_integracao_id is not distinct from p_execucao_id and p.ordem = 1;
  update public.operacoes_criacao_grupo_whatsapp
  set primeiro_aluno_id = primeiro.aluno_id, primeira_matricula_id = primeiro.matricula_id,
      primeiro_pagamento_id = primeiro.pagamento_id
  where id = r.operacao_id and execucao_integracao_id is not distinct from p_execucao_id;
  return pg_catalog.to_jsonb(r) || pg_catalog.jsonb_build_object(
    'participantes', lista, 'primeiro_aluno_id', primeiro.aluno_id, 'telefone', primeiro.telefone
  );
end $function$;

revoke all on function integracao_privada.reservar_criacao_grupo_whatsapp_multipla(uuid,uuid,integer,integer,uuid,uuid) from public, anon, authenticated, service_role, magika_integracao;

CREATE OR REPLACE FUNCTION public.reservar_criacao_grupo_whatsapp_multipla(p_turma_id uuid, p_worker_id uuid, p_lease_segundos integer, p_max_participantes integer)
 RETURNS jsonb
 LANGUAGE sql SECURITY DEFINER SET search_path TO ''
AS $function$
  select integracao_privada.reservar_criacao_grupo_whatsapp_multipla(p_turma_id,p_worker_id,p_lease_segundos,p_max_participantes,null,null);
$function$;

CREATE FUNCTION public.reservar_criacao_grupo_whatsapp_multipla_integracao(p_execucao_id uuid, p_turma_id uuid, p_worker_id uuid, p_lease_segundos integer, p_max_participantes integer)
 RETURNS jsonb
 LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
begin
  perform integracao_privada.verificar_executor(p_execucao_id);
  return integracao_privada.reservar_criacao_grupo_whatsapp_multipla(p_turma_id,p_worker_id,p_lease_segundos,p_max_participantes,p_execucao_id,auth.uid());
end;
$function$;

revoke all on function public.reservar_criacao_grupo_whatsapp_multipla_integracao(uuid,uuid,uuid,integer,integer) from public, anon, authenticated, service_role, magika_integracao;

grant execute on function public.reservar_criacao_grupo_whatsapp_multipla_integracao(uuid,uuid,uuid,integer,integer) to magika_integracao;

CREATE OR REPLACE FUNCTION integracao_privada.validar_primeiro_aluno_criacao_grupo_whatsapp(p_operacao_id uuid, p_worker_id uuid, p_lease_token uuid, p_execucao_id uuid, p_identidade uuid)
 RETURNS TABLE(aluno_id uuid, telefone text, jid text)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_op public.operacoes_criacao_grupo_whatsapp%rowtype;
begin
  select * into v_op
  from public.operacoes_criacao_grupo_whatsapp
  where id = p_operacao_id and execucao_integracao_id is not distinct from p_execucao_id
    and executor_integracao_lease_id is not distinct from p_identidade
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
  from integracao_privada.elegiveis_criacao_grupo_multipla(v_op.turma_id,p_execucao_id) e
  join public.alunos a on a.id=e.aluno_id
  where (e.aluno_id,e.matricula_id,e.pagamento_id,e.jid)=
    (v_op.primeiro_aluno_id,v_op.primeira_matricula_id,v_op.primeiro_pagamento_id,v_op.primeiro_jid_planejado);

  if not found then
    raise exception 'O primeiro aluno perdeu a elegibilidade antes da criacao do grupo.';
  end if;
end;
$function$;

revoke all on function integracao_privada.validar_primeiro_aluno_criacao_grupo_whatsapp(uuid,uuid,uuid,uuid,uuid) from public, anon, authenticated, service_role, magika_integracao;

CREATE OR REPLACE FUNCTION public.validar_primeiro_aluno_criacao_grupo_whatsapp(p_operacao_id uuid, p_worker_id uuid, p_lease_token uuid)
 RETURNS TABLE(aluno_id uuid, telefone text, jid text)
 LANGUAGE sql SECURITY DEFINER SET search_path TO ''
AS $function$
  select * from integracao_privada.validar_primeiro_aluno_criacao_grupo_whatsapp(p_operacao_id,p_worker_id,p_lease_token,null,null);
$function$;

CREATE FUNCTION public.validar_primeiro_aluno_criacao_grupo_whatsapp_integracao(p_execucao_id uuid, p_operacao_id uuid, p_worker_id uuid, p_lease_token uuid)
 RETURNS TABLE(aluno_id uuid, telefone text, jid text)
 LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
begin
  perform integracao_privada.verificar_executor(p_execucao_id);
  return query select * from integracao_privada.validar_primeiro_aluno_criacao_grupo_whatsapp(p_operacao_id,p_worker_id,p_lease_token,p_execucao_id,auth.uid());
end;
$function$;

revoke all on function public.validar_primeiro_aluno_criacao_grupo_whatsapp_integracao(uuid,uuid,uuid,uuid) from public, anon, authenticated, service_role, magika_integracao;

grant execute on function public.validar_primeiro_aluno_criacao_grupo_whatsapp_integracao(uuid,uuid,uuid,uuid) to magika_integracao;

commit;
