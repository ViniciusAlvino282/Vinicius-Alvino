-- Candidato de laboratório. Usa o limite do bot e conta entradas autorizadas na chamada externa.
BEGIN;
DO $$ BEGIN IF current_database() !~ '^magika_concorrencia_[a-f0-9]{10}$' OR session_user <> 'postgres' THEN RAISE EXCEPTION 'Somente laboratorio'; END IF; END $$;

ALTER TABLE integracao_privada.execucoes ADD COLUMN bot_criacao_id uuid REFERENCES public.bots(id) ON DELETE RESTRICT;
ALTER TABLE public.operacoes_criacao_grupo_whatsapp ADD COLUMN tentativas_externas integer NOT NULL DEFAULT 0 CHECK (tentativas_externas>=0);
-- O contador legado registra reservas. A evidência histórica de início é independente dele.
UPDATE public.operacoes_criacao_grupo_whatsapp SET tentativas_externas=1
WHERE chamada_externa_iniciada_em IS NOT NULL
   OR (status = 'falha'
       AND whatsapp_group_jid IS NULL
       AND resultado->'reconciliacao'->>'consulta_conclusiva' = 'true'
       AND resultado->'reconciliacao'->>'grupo_encontrado' = 'false');

CREATE FUNCTION magika_private.limite_tentativas_criacao(p_worker_id uuid,p_execucao_id uuid,p_identidade uuid)
RETURNS integer LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE teto integer;
BEGIN
 IF p_execucao_id IS NULL THEN
  RETURN magika_private.limite_worker_vinculado(p_worker_id,'criacao');
 END IF;
 PERFORM integracao_privada.verificar_executor(p_execucao_id);
 IF p_identidade IS DISTINCT FROM auth.uid() THEN
  RAISE EXCEPTION 'Identidade de integracao nao autorizada.' USING ERRCODE='42501';
 END IF;
 SELECT c.limite_tentativas INTO teto
 FROM integracao_privada.execucoes e JOIN public.bots b ON b.id=e.bot_criacao_id
 JOIN public.configuracoes_bot c ON c.bot_id=b.id
 WHERE e.id=p_execucao_id AND b.ativo AND NOT b.habilitado_operacao
 FOR SHARE OF b,c;
 IF teto IS NULL THEN RAISE EXCEPTION 'Bot da execucao indisponivel.' USING ERRCODE='42501'; END IF;
 RETURN teto;
END $$;
REVOKE ALL ON FUNCTION magika_private.limite_tentativas_criacao(uuid,uuid,uuid) FROM PUBLIC,anon,authenticated,service_role,magika_integracao,magika_simulador,magika_integracao_api;

CREATE OR REPLACE FUNCTION integracao_privada.marcar_inicio_criacao_grupo_whatsapp(p_operacao_id uuid, p_worker_id uuid, p_lease_token uuid, p_execucao_id uuid, p_identidade uuid)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $function$
DECLARE teto integer; turma uuid;
BEGIN
 teto:=magika_private.limite_tentativas_criacao(p_worker_id,p_execucao_id,p_identidade);
 SELECT o.turma_id INTO turma FROM public.operacoes_criacao_grupo_whatsapp o
 WHERE o.id=p_operacao_id AND o.execucao_integracao_id IS NOT DISTINCT FROM p_execucao_id
   AND o.executor_integracao_lease_id IS NOT DISTINCT FROM p_identidade
   AND o.worker_id=p_worker_id AND o.lease_token=p_lease_token;
 IF NOT FOUND THEN RETURN false; END IF;
 -- Mesma ordem da reserva e da reconciliação. O total da turma é lido depois do lock.
 PERFORM pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(turma::text,0));
 UPDATE public.operacoes_criacao_grupo_whatsapp o
 SET chamada_externa_iniciada_em=pg_catalog.clock_timestamp(),
     tentativas_externas=o.tentativas_externas+1,updated_at=pg_catalog.clock_timestamp()
 WHERE o.id=p_operacao_id AND o.turma_id=turma AND o.execucao_integracao_id IS NOT DISTINCT FROM p_execucao_id
   AND o.executor_integracao_lease_id IS NOT DISTINCT FROM p_identidade
   AND o.status='processando' AND o.worker_id=p_worker_id AND o.lease_token=p_lease_token
   AND o.lease_expires_at>pg_catalog.clock_timestamp() AND o.chamada_externa_iniciada_em IS NULL
   AND (p_execucao_id IS NULL OR o.ambiente_criacao='INTEGRACAO')
   AND (SELECT coalesce(sum(h.tentativas_externas),0) FROM public.operacoes_criacao_grupo_whatsapp h
        WHERE h.turma_id=turma AND h.execucao_integracao_id IS NOT DISTINCT FROM p_execucao_id)<teto
   AND NOT EXISTS (SELECT 1 FROM public.operacoes_criacao_grupo_whatsapp h
        WHERE h.turma_id=turma AND h.execucao_integracao_id IS NOT DISTINCT FROM p_execucao_id
          AND h.tentativas_externas=0 AND (h.resultado ? 'reconciliacao' OR h.status IN ('grupo_criado','concluida')));
 -- Uma repetição nunca autoriza outra chamada externa.
 RETURN FOUND;
END $function$;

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
  v_limite integer;
  v_tentativas bigint;
  v_ultimo_inicio timestamptz;
  v_falhas_internas bigint;
  v_ultima_falha timestamptz;
begin
  v_limite := magika_private.limite_tentativas_criacao(p_worker_id,p_execucao_id,p_identidade);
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

  -- Ha sinal de trabalho externo sem evidencia suficiente para debitar uma tentativa.
  if exists (select 1 from public.operacoes_criacao_grupo_whatsapp h
    where h.turma_id=p_turma_id and h.execucao_integracao_id is not distinct from p_execucao_id
      and h.tentativas_externas=0 and (h.resultado ? 'reconciliacao' or h.status in ('grupo_criado','concluida'))) then
    return query select 'historico_indeterminado'::text,null::uuid,null::uuid,null::timestamptz,
      null::uuid,null::uuid,null::uuid,null::text,v_nome,null::text;
    return;
  end if;

  select coalesce(sum(h.tentativas_externas),0),
         max(h.created_at) filter (where h.tentativas_externas>0)
  into v_tentativas,v_ultimo_inicio
  from public.operacoes_criacao_grupo_whatsapp h
  where h.turma_id=p_turma_id and h.execucao_integracao_id is not distinct from p_execucao_id;

  if v_tentativas>=v_limite then
    return query select 'tentativas_esgotadas'::text,null::uuid,null::uuid,null::timestamptz,
      null::uuid,null::uuid,null::uuid,null::text,v_nome,null::text;
    return;
  end if;

  -- Falhas antes do marcador sao um ciclo separado, sem debitar chamadas externas.
  select count(*),max(h.updated_at) into v_falhas_internas,v_ultima_falha
  from public.operacoes_criacao_grupo_whatsapp h
  where h.turma_id=p_turma_id and h.execucao_integracao_id is not distinct from p_execucao_id
    and h.status='falha' and h.tentativas_externas=0
    and (v_ultimo_inicio is null or h.created_at>v_ultimo_inicio);
  if v_falhas_internas>=v_limite then
    return query select 'falhas_internas_esgotadas'::text,null::uuid,null::uuid,null::timestamptz,
      null::uuid,null::uuid,null::uuid,null::text,v_nome,null::text;
    return;
  end if;
  if v_ultima_falha+interval '1 minute'>pg_catalog.clock_timestamp() then
    return query select 'aguardando_reagendamento'::text,null::uuid,null::uuid,null::timestamptz,
      null::uuid,null::uuid,null::uuid,null::text,v_nome,null::text;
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

COMMIT;
