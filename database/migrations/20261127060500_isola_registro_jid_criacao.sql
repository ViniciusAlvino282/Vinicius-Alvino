begin;

-- O endereço sintético de uma criação é estável e reservado à operação.
-- Os checks também protegem gravações por recuperação e caminhos legados.
alter table public.operacoes_criacao_grupo_whatsapp
  add constraint jid_criacao_coerente_com_escopo check (
    whatsapp_group_jid is null or case when execucao_integracao_id is null
      then whatsapp_group_jid !~* '^mg-int-'
      else whatsapp_group_jid = 'mg-int-' || id::text || '@g.us'
    end
  );

alter table public.grupos_whatsapp
  add constraint jid_grupo_coerente_com_escopo check (
    whatsapp_group_id is null or case when execucao_integracao_id is null
      then whatsapp_group_id !~* '^mg-int-'
      else whatsapp_group_id ~ '^mg-int-[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}@g[.]us$'
    end
  );

create function integracao_privada.registrar_grupo_criado_whatsapp(
  p_operacao_id uuid, p_worker_id uuid, p_lease_token uuid, p_whatsapp_group_jid text,
  p_execucao_id uuid, p_identidade uuid, p_referencia text, p_conta text
) returns boolean language plpgsql security definer set search_path = '' as $$
declare
  op public.operacoes_criacao_grupo_whatsapp%rowtype;
begin
  if p_whatsapp_group_jid is null or p_whatsapp_group_jid !~ '^[[:alnum:]_.-]+@g[.]us$'
    or (p_execucao_id is null and p_whatsapp_group_jid ~* '^mg-int-')
    or (p_execucao_id is not null and p_whatsapp_group_jid is distinct from 'mg-int-' || p_operacao_id::text || '@g.us') then
    raise exception 'JID de grupo invalido.';
  end if;

  select * into op from public.operacoes_criacao_grupo_whatsapp
  where id=p_operacao_id and execucao_integracao_id is not distinct from p_execucao_id
    and executor_integracao_lease_id is not distinct from p_identidade
    and worker_id=p_worker_id and lease_token=p_lease_token
  for update;
  if not found then return false; end if;

  if p_execucao_id is not null then
    perform integracao_privada.verificar_executor(p_execucao_id);
    if op.ambiente_criacao is distinct from 'INTEGRACAO'
      or op.referencia_criacao is null or op.referencia_criacao is distinct from p_referencia
      or op.conta_criacao is null or op.conta_criacao is distinct from p_conta then
      return false;
    end if;
  end if;

  if op.chamada_externa_iniciada_em is null or op.lease_expires_at is null
    or op.lease_expires_at <= pg_catalog.clock_timestamp() then return false; end if;
  if p_execucao_id is not null and op.status='grupo_criado' then
    return op.whatsapp_group_jid is not distinct from p_whatsapp_group_jid;
  end if;
  if op.status <> 'processando' then return false; end if;

  update public.operacoes_criacao_grupo_whatsapp
  set status='grupo_criado', whatsapp_group_jid=p_whatsapp_group_jid,
      updated_at=pg_catalog.clock_timestamp()
  where id=op.id and execucao_integracao_id is not distinct from p_execucao_id;
  return found;
end;
$$;
revoke all on function integracao_privada.registrar_grupo_criado_whatsapp(uuid,uuid,uuid,text,uuid,uuid,text,text)
  from public, anon, authenticated, service_role, magika_integracao;

create or replace function public.registrar_grupo_criado_whatsapp(
  p_operacao_id uuid, p_worker_id uuid, p_lease_token uuid, p_whatsapp_group_jid text
) returns boolean language sql security definer set search_path = '' as $$
  select integracao_privada.registrar_grupo_criado_whatsapp(
    p_operacao_id,p_worker_id,p_lease_token,p_whatsapp_group_jid,null,null,null,null
  );
$$;

create function public.registrar_grupo_criado_integracao(
  p_execucao_id uuid, p_operacao_id uuid, p_worker_id uuid, p_lease_token uuid,
  p_whatsapp_group_jid text, p_referencia text, p_conta text
) returns boolean language plpgsql security definer set search_path = '' as $$
begin
  perform integracao_privada.verificar_executor(p_execucao_id);
  return integracao_privada.registrar_grupo_criado_whatsapp(
    p_operacao_id,p_worker_id,p_lease_token,p_whatsapp_group_jid,p_execucao_id,auth.uid(),p_referencia,p_conta
  );
end;
$$;
revoke all on function public.registrar_grupo_criado_integracao(uuid,uuid,uuid,uuid,text,text,text)
  from public, anon, authenticated, service_role, magika_integracao;
grant execute on function public.registrar_grupo_criado_integracao(uuid,uuid,uuid,uuid,text,text,text)
  to magika_integracao;

CREATE OR REPLACE FUNCTION public.mutacao_whatsapp_elegivel(p_op public.operacoes_grupo_whatsapp, p_jid text)
 RETURNS boolean
 LANGUAGE sql
 SET search_path TO ''
AS $function$
  select p_jid is not null and exists(select 1 from public.alunos a
      where a.id=p_op.aluno_id and public.pn_cadastrado_elegivel(a.telefone)=p_jid)
    and exists(select 1 from public.grupos_whatsapp g where g.id=p_op.grupo_id
      and g.ativo and g.autorizado and g.disponivel_no_whatsapp and g.modo_operacao='operacao_controlada'
      and g.execucao_integracao_id is not distinct from p_op.execucao_integracao_id
      and case when p_op.execucao_integracao_id is null
        then g.whatsapp_group_id ~ '^[0-9]+(-[0-9]+)?@g[.]us$'
        else g.whatsapp_group_id ~ '^mg-int-' end)
    and not exists(select 1 from public.operacoes_grupo_whatsapp outra
      where outra.id<>p_op.id and outra.aluno_id=p_op.aluno_id and outra.grupo_id=p_op.grupo_id
        and (outra.status='indeterminada' or (outra.status='processando' and outra.mutacao_autorizada_em is not null
          and outra.mutacao_revogada_em is null and outra.mutacao_reconciliada_em is null)))
    and (p_op.compensacao_remocao_id is null or exists (
      select 1 from public.operacoes_grupo_whatsapp origem
      where origem.id=p_op.compensacao_remocao_id and origem.aluno_id=p_op.aluno_id and origem.grupo_id=p_op.grupo_id
        and origem.acao='remover' and origem.status='concluida' and origem.mutacao_reconciliada_em is not null
        and origem.resultado->'reconciliacao_mutacao'->>'presenca'='ausente'
        and origem.compensacao_operacao_id=p_op.id
    ))
    and case p_op.acao
      when 'adicionar' then public.inclusao_elegivel_para_mutacao(p_op)
      when 'remover' then
        exists(select 1 from public.participacoes_grupo p where p.aluno_id=p_op.aluno_id and p.grupo_id=p_op.grupo_id
          and p.status='remocao_pendente')
        and not exists(select 1 from public.periodos_acesso p where p.aluno_id=p_op.aluno_id and p.grupo_id=p_op.grupo_id
          and p.status in ('ativo','agendado') and p.termina_em>clock_timestamp())
        and not exists(select 1 from public.operacoes_grupo_whatsapp o where o.aluno_id=p_op.aluno_id and o.grupo_id=p_op.grupo_id
          and o.acao='adicionar' and o.status in ('pendente','processando','falha','indeterminada'))
      else false end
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
       and (v_op.lease_expires_at is null or v_op.lease_expires_at <= pg_catalog.clock_timestamp()) then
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
  v_expira := pg_catalog.clock_timestamp() + pg_catalog.make_interval(secs => p_lease_segundos);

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

commit;
