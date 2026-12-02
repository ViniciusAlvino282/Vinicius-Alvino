-- Somente laboratorio composto. Mantem filtros e titular das definicoes de integracao.
-- O limite simulado pertence a execucao e independe do bot operacional.
BEGIN;
DO $$ BEGIN IF current_database() !~ '^magika_concorrencia_[a-f0-9]{10}$' OR session_user <> 'postgres' THEN RAISE EXCEPTION 'Somente laboratorio'; END IF; END $$;
ALTER TABLE integracao_privada.execucoes ADD COLUMN limite_tentativas_participacao integer
 NOT NULL DEFAULT 3 CHECK (limite_tentativas_participacao BETWEEN 1 AND 10);
CREATE FUNCTION magika_private.limite_worker_vinculado(p_worker uuid,p_finalidade text)
RETURNS integer LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE b uuid; s uuid;
BEGIN
 SELECT v.sessao_id, sb.bot_id INTO s,b
 FROM magika_private.vinculos_workers_operacionais v
 JOIN public.sessoes_bot sb ON sb.id=v.sessao_id
 WHERE v.worker_id=p_worker AND v.usuario_id=auth.uid();
 RETURN magika_private.validar_vinculo_worker_operacional(p_worker,b,s,p_finalidade);
END $$;
REVOKE ALL ON FUNCTION magika_private.limite_worker_vinculado(uuid,text) FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION public.transicionar_mutacao_whatsapp(
  p_operacao_id uuid,p_worker_id uuid,p_lease_token uuid,p_fase text,p_jid text DEFAULT NULL
) RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $function$
DECLARE finalidade text;
BEGIN
  IF p_fase IN ('autorizar','iniciar') THEN
    SELECT CASE o.acao WHEN 'adicionar' THEN 'inclusao' WHEN 'remover' THEN 'remocao' END INTO finalidade
    FROM public.operacoes_grupo_whatsapp o
    WHERE o.id=p_operacao_id AND o.execucao_integracao_id IS NULL
      AND o.worker_id=p_worker_id AND o.lease_token=p_lease_token;
    IF finalidade IS NULL THEN RETURN false; END IF;
    PERFORM magika_private.limite_worker_vinculado(p_worker_id,finalidade);
  END IF;
  -- Retornos tardios continuam sujeitos ao titular e à credencial gravados pela função privada.
  RETURN integracao_privada.transicionar_mutacao_whatsapp(
    p_operacao_id,p_worker_id,p_lease_token,p_fase,p_jid,NULL,NULL
  );
END $function$;

CREATE OR REPLACE FUNCTION public.reivindicar_notificacoes(
  p_limite integer DEFAULT 10,p_worker_id uuid DEFAULT NULL,p_lease_segundos integer DEFAULT 600
) RETURNS TABLE(notificacao_id uuid,aluno_id uuid,aluno_nome text,telefone text,grupo_id uuid,grupo_nome text,
  tipo text,mensagem text,tentativas integer,worker_id uuid,lease_token uuid,lease_expires_at timestamptz)
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $function$
BEGIN
  PERFORM magika_private.limite_worker_vinculado(p_worker_id,'notificacao');
  -- O contrato da fila continua aplicando seu teto de cinco, independente do limite do bot.
  RETURN QUERY SELECT * FROM integracao_privada.reivindicar_notificacoes(p_limite,p_worker_id,p_lease_segundos,NULL,NULL);
END $function$;

CREATE OR REPLACE FUNCTION public.iniciar_envio_notificacao(p_notificacao_id uuid,p_worker_id uuid,p_lease_token uuid)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $function$
BEGIN
  PERFORM magika_private.limite_worker_vinculado(p_worker_id,'notificacao');
  UPDATE public.notificacoes n
  SET envio_iniciado_em=pg_catalog.now(),lease_expires_at=pg_catalog.now()+interval '10 minutes',updated_at=pg_catalog.now()
  WHERE n.execucao_integracao_id IS NULL AND n.id=p_notificacao_id AND n.status='processando'
    AND n.worker_id=p_worker_id AND n.lease_token=p_lease_token
    AND n.lease_expires_at>pg_catalog.now() AND n.envio_iniciado_em IS NULL;
  RETURN FOUND;
END $function$;

CREATE OR REPLACE FUNCTION public.marcar_notificacao_com_falha(p_notificacao_id uuid, p_erro text, p_aguardar_segundos integer DEFAULT 300, p_worker_id uuid DEFAULT NULL::uuid, p_lease_token uuid DEFAULT NULL::uuid)
 RETURNS boolean
 LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
declare v_atualizadas integer;
begin
  PERFORM magika_private.limite_worker_vinculado(p_worker_id,'notificacao');
  if p_aguardar_segundos is null or p_aguardar_segundos<0 or p_aguardar_segundos>86400 then
    raise exception 'Intervalo de nova tentativa deve estar entre 0 e 86400 segundos.';
  end if;
  update public.notificacoes
     set status='falha',
         ultimo_erro=left(coalesce(nullif(p_erro,''),'Falha sem detalhe informado.'),2000),
         agendada_para=pg_catalog.now()+(p_aguardar_segundos*interval '1 second'),
         worker_id=null,lease_token=null,lease_expires_at=null,
         envio_iniciado_em=null,updated_at=pg_catalog.now()
   where execucao_integracao_id is null and id=p_notificacao_id and status='processando'
     and worker_id=p_worker_id and lease_token=p_lease_token
     and p_worker_id is not null and p_lease_token is not null
     and envio_iniciado_em is null;
  get diagnostics v_atualizadas=row_count;
  return v_atualizadas=1;
end;
$function$;

CREATE OR REPLACE FUNCTION public.marcar_notificacao_enviada(p_notificacao_id uuid, p_id_externo text, p_worker_id uuid DEFAULT NULL::uuid, p_lease_token uuid DEFAULT NULL::uuid)
 RETURNS boolean
 LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
declare
  v_id_externo text;
  v_atualizadas integer;
begin
  PERFORM magika_private.limite_worker_vinculado(p_worker_id,'notificacao');
  v_id_externo:=nullif(pg_catalog.btrim(p_id_externo),'');
  if v_id_externo is null then
    raise exception 'Identificador externo do envio e obrigatorio.';
  end if;
  update public.notificacoes
     set status='enviada',enviada_em=pg_catalog.now(),id_externo=v_id_externo,
         ultimo_erro=null,worker_id=null,lease_token=null,lease_expires_at=null,
         updated_at=pg_catalog.now()
   where execucao_integracao_id is null and id=p_notificacao_id and status='processando'
     and worker_id=p_worker_id and lease_token=p_lease_token
     and p_worker_id is not null and p_lease_token is not null
     and envio_iniciado_em is not null;
  get diagnostics v_atualizadas=row_count;
  return v_atualizadas=1;
end;
$function$;

CREATE OR REPLACE FUNCTION public.marcar_notificacao_indeterminada(p_notificacao_id uuid, p_erro text, p_worker_id uuid, p_lease_token uuid)
 RETURNS boolean
 LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
declare v_atualizadas integer;
begin
  PERFORM magika_private.limite_worker_vinculado(p_worker_id,'notificacao');
  update public.notificacoes
     set status='resultado_indeterminado',
         ultimo_erro=left(coalesce(nullif(p_erro,''),'Resultado indeterminado; verificar antes de reenviar.'),2000),
         worker_id=null,lease_token=null,lease_expires_at=null,updated_at=pg_catalog.now()
   where execucao_integracao_id is null and id=p_notificacao_id and status='processando'
     and worker_id=p_worker_id and lease_token=p_lease_token
     and p_worker_id is not null and p_lease_token is not null
     and envio_iniciado_em is not null;
  get diagnostics v_atualizadas=row_count;
  return v_atualizadas=1;
end;
$function$;

REVOKE EXECUTE ON FUNCTION public.reivindicar_notificacoes(integer,uuid,integer),
  public.iniciar_envio_notificacao(uuid,uuid,uuid),
  public.marcar_notificacao_com_falha(uuid,text,integer,uuid,uuid),
  public.marcar_notificacao_enviada(uuid,text,uuid,uuid),
  public.marcar_notificacao_indeterminada(uuid,text,uuid,uuid)
FROM PUBLIC, anon, service_role;
GRANT EXECUTE ON FUNCTION public.reivindicar_notificacoes(integer,uuid,integer),
  public.iniciar_envio_notificacao(uuid,uuid,uuid),
  public.marcar_notificacao_com_falha(uuid,text,integer,uuid,uuid),
  public.marcar_notificacao_enviada(uuid,text,uuid,uuid),
  public.marcar_notificacao_indeterminada(uuid,text,uuid,uuid)
TO authenticated;


CREATE OR REPLACE FUNCTION integracao_privada.reivindicar_inclusao_especifica(p_worker_id uuid, p_operacao_id uuid, p_lease_segundos integer, p_execucao_id uuid, p_identidade uuid)
 RETURNS TABLE(operacao_id uuid, lease_token uuid, lease_expires_at timestamp with time zone, pagamento_id uuid, matricula_id uuid, aluno_id uuid, aluno_telefone text, grupo_id uuid, grupo_jid text, comprado_em timestamp with time zone, duracao_dias integer, turma_inicio_em timestamp with time zone, fuso_horario text, tipo_concessao text, periodo_origem_id uuid, periodo_base_id uuid)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_aluno_id uuid;
  v_grupo_id uuid;
  v_op public.operacoes_grupo_whatsapp%rowtype;
  v_plano jsonb;
  v_limite integer;
begin
  if p_execucao_id is null then
    -- A confirmacao multipla materializa uma primeira concessao ja observada no grupo.
    -- A entrada publica de inclusao continua exigindo seu proprio vinculo.
    select c.limite_tentativas into v_limite
    from public.operacoes_grupo_whatsapp i
    join public.grupos_whatsapp g on g.id=i.grupo_id and g.execucao_integracao_id is null
    join public.turmas_grupos_whatsapp tg on tg.grupo_whatsapp_id=g.id and tg.ativo
    join public.operacoes_criacao_grupo_whatsapp o on o.turma_id=tg.turma_id
      and o.whatsapp_group_jid=g.whatsapp_group_id and o.execucao_integracao_id is null
    join public.participantes_criacao_grupo_whatsapp p on p.operacao_criacao_id=o.id
      and (p.aluno_id,p.matricula_id,p.pagamento_id)=(i.aluno_id,i.matricula_id,i.pagamento_id)
    join magika_private.titulares_operacionais t on t.fila='criacao' AND t.operacao_id=o.id
      and t.worker_id=p_worker_id and t.usuario_id=auth.uid() and t.lease_token=o.lease_token
    join magika_private.vinculos_workers_operacionais v on v.worker_id=t.worker_id
      and v.usuario_id=t.usuario_id and v.finalidade='criacao'
    join public.sessoes_bot sb on sb.id=v.sessao_id
    join public.configuracoes_bot c on c.bot_id=sb.bot_id
    where i.id=p_operacao_id and i.execucao_integracao_id is null and i.acao='adicionar'
      and i.tipo_concessao='primeira_concessao' and i.status='pendente' and i.tentativas=0
      and o.status='grupo_criado' and o.worker_id=p_worker_id and o.chamada_externa_iniciada_em is not null
      and o.lease_expires_at>clock_timestamp() and p.status='presente';
    if not found then
      v_limite := magika_private.limite_worker_vinculado(p_worker_id,'inclusao');
    end if;
  else
    perform integracao_privada.verificar_executor(p_execucao_id);
    if p_identidade is distinct from auth.uid() then
      raise exception 'Identidade de integracao nao autorizada.' using errcode='42501';
    end if;
    select e.limite_tentativas_participacao into strict v_limite
      from integracao_privada.execucoes e where e.id=p_execucao_id;
  end if;
  if p_worker_id is null or p_operacao_id is null then
    raise exception 'Worker e operacao sao obrigatorios.';
  end if;
  if p_lease_segundos is null or p_lease_segundos < 30 or p_lease_segundos > 900 then
    raise exception 'Lease deve estar entre 30 e 900 segundos.';
  end if;

  select o.aluno_id, o.grupo_id into v_aluno_id, v_grupo_id
  from public.operacoes_grupo_whatsapp o
  where o.execucao_integracao_id is not distinct from p_execucao_id and o.id = p_operacao_id and o.acao = 'adicionar';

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
  where o.execucao_integracao_id is not distinct from p_execucao_id and o.id = p_operacao_id and o.acao = 'adicionar'
    and o.status = 'processando'
    and (o.lease_expires_at is null or o.lease_expires_at <= pg_catalog.now());

  select * into v_op from public.operacoes_grupo_whatsapp o
  where o.execucao_integracao_id is not distinct from p_execucao_id and o.id = p_operacao_id
    and o.acao = 'adicionar' and o.tipo_concessao = 'renovacao'
    and o.status in ('pendente','falha') and o.agendada_para <= pg_catalog.now() and o.tentativas < v_limite
  for update;
  if found then
    v_plano := public.calcular_renovacao_whatsapp(v_op);
    if v_plano ? 'motivo' then
      perform public.bloquear_renovacao_whatsapp(v_op.id,v_plano->>'motivo');
      return;
    end if;
  end if;


  -- Per?odos de origem nunca s?o substitu?dos. Uma solicita??o futura
  -- conserva a fila e a elegibilidade volta a ser avaliada quando vencer a espera.
  update public.operacoes_grupo_whatsapp o
  set agendada_para = case when p.status in ('ativo','agendado') and p.inicio_em > clock_timestamp()
        and p.termina_em > p.inicio_em then p.inicio_em else o.agendada_para end,
      ultimo_erro = case when p.status in ('ativo','agendado') and p.inicio_em > clock_timestamp()
        and p.termina_em > p.inicio_em then 'periodo_origem_aguardando_vigencia'
        else 'periodo_origem_sem_vigencia' end
  from public.periodos_acesso p
  where o.execucao_integracao_id is not distinct from p_execucao_id and o.id=p_operacao_id
    and o.acao='adicionar' and o.tipo_concessao='reinsercao'
    and o.status in ('pendente','falha') and o.tentativas < v_limite and p.id=o.periodo_origem_id
    and p.execucao_integracao_id is not distinct from p_execucao_id
    and p.aluno_id=o.aluno_id and p.grupo_id=o.grupo_id
    and not public.periodo_vigente_para_reinsercao(p,pg_catalog.clock_timestamp());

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
    where o.execucao_integracao_id is not distinct from p_execucao_id and o.id = p_operacao_id and o.acao = 'adicionar'
      and o.status in ('pendente','falha')
      and o.agendada_para <= pg_catalog.now()
      and o.tentativas < v_limite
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
            where pa.execucao_integracao_id is not distinct from p_execucao_id and pa.id = o.periodo_origem_id and pa.aluno_id = o.aluno_id
              and pa.grupo_id = o.grupo_id
              and public.periodo_vigente_para_reinsercao(pa,pg_catalog.clock_timestamp())
          ))
      )
      and not exists (
        select 1
        from public.operacoes_grupo_whatsapp rem
        where rem.execucao_integracao_id is not distinct from p_execucao_id and rem.aluno_id = o.aluno_id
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
        executor_integracao_lease_id = p_identidade,
        lease_token = pg_catalog.gen_random_uuid(),
        lease_expires_at = pg_catalog.now() + pg_catalog.make_interval(secs => p_lease_segundos),
        iniciado_em = pg_catalog.now(), updated_at = pg_catalog.now(), ultimo_erro = null
    from candidato c where o.execucao_integracao_id is not distinct from p_execucao_id and o.id = c.id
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

CREATE OR REPLACE FUNCTION integracao_privada.reivindicar_remocao_especifica(p_worker_id uuid, p_operacao_id uuid, p_lease_segundos integer, p_execucao_id uuid, p_identidade uuid)
 RETURNS TABLE(operacao_id uuid, lease_token uuid, lease_expires_at timestamp with time zone, participacao_id uuid, aluno_id uuid, aluno_telefone text, grupo_id uuid, grupo_jid text)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_aluno_id uuid;
  v_grupo_id uuid;
  v_limite integer;
begin
  if p_execucao_id is null then
    v_limite := magika_private.limite_worker_vinculado(p_worker_id,'remocao');
  else
    perform integracao_privada.verificar_executor(p_execucao_id);
    if p_identidade is distinct from auth.uid() then
      raise exception 'Identidade de integracao nao autorizada.' using errcode='42501';
    end if;
    select e.limite_tentativas_participacao into strict v_limite
      from integracao_privada.execucoes e where e.id=p_execucao_id;
  end if;
  if p_worker_id is null or p_operacao_id is null then
    raise exception 'Worker e operação são obrigatórios.';
  end if;
  if p_lease_segundos is null or p_lease_segundos < 30 or p_lease_segundos > 900 then
    raise exception 'Lease deve estar entre 30 e 900 segundos.';
  end if;

  -- Obtém a chave lógica sem bloquear a linha; depois serializa aluno/grupo.
  select o.aluno_id, o.grupo_id
  into v_aluno_id, v_grupo_id
  from public.operacoes_grupo_whatsapp o
  where o.execucao_integracao_id is not distinct from p_execucao_id and o.id = p_operacao_id and o.acao = 'remover';

  if not found then
    raise exception 'Operação de remoção não encontrada.';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(v_aluno_id::text || ':' || v_grupo_id::text, 0)
  );

  update public.operacoes_grupo_whatsapp o
  set status = 'indeterminada',
      ultimo_erro = 'Lease expirado; resultado externo precisa ser reconciliado.',
      worker_id = null,
      lease_token = null,
      lease_expires_at = null,
      updated_at = pg_catalog.now()
  where o.execucao_integracao_id is not distinct from p_execucao_id and o.id = p_operacao_id
    and o.acao = 'remover'
    and o.status = 'processando'
    and (o.lease_expires_at is null or o.lease_expires_at <= pg_catalog.now());

  return query
  with candidato as (
    select o.id
    from public.operacoes_grupo_whatsapp o
    join lateral (
      select part.id, part.status
      from public.participacoes_grupo part
      where part.execucao_integracao_id is not distinct from p_execucao_id and part.aluno_id = o.aluno_id
        and part.grupo_id = o.grupo_id
      order by part.created_at desc, part.id desc
      limit 1
    ) part on part.status = 'remocao_pendente'
    join public.alunos a
      on a.id = o.aluno_id
     and nullif(pg_catalog.btrim(a.telefone), '') is not null
    join public.grupos_whatsapp g
      on g.id = o.grupo_id
     and g.ativo = true
     and g.autorizado = true
     and g.disponivel_no_whatsapp = true
     and g.modo_operacao = 'operacao_controlada'
     and right(g.whatsapp_group_id, 5) = '@g.us'
    where o.execucao_integracao_id is not distinct from p_execucao_id and o.id = p_operacao_id
      and o.acao = 'remover'
      and o.status in ('pendente','falha')
      and o.agendada_para <= pg_catalog.now()
      and o.tentativas < v_limite
      and not exists (
        select 1 from public.periodos_acesso pa
        where pa.execucao_integracao_id is not distinct from p_execucao_id and pa.aluno_id = o.aluno_id
          and pa.grupo_id = o.grupo_id
          and pa.status in ('ativo','agendado')
          and pa.termina_em > pg_catalog.now()
      )
      and not exists (
        select 1 from public.operacoes_grupo_whatsapp addop
        where addop.execucao_integracao_id is not distinct from p_execucao_id and addop.aluno_id = o.aluno_id
          and addop.grupo_id = o.grupo_id
          and addop.acao = 'adicionar'
          and addop.status in ('pendente','processando','falha','indeterminada')
      )
    for update of o skip locked
  ),
  atualizada as (
    update public.operacoes_grupo_whatsapp o
    set status = 'processando',
        tentativas = o.tentativas + 1,
        worker_id = p_worker_id,
        executor_integracao_lease_id = p_identidade,
        lease_token = pg_catalog.gen_random_uuid(),
        lease_expires_at = pg_catalog.now() + pg_catalog.make_interval(secs => p_lease_segundos),
        iniciado_em = pg_catalog.now(),
        updated_at = pg_catalog.now(),
        ultimo_erro = null
    from candidato c
    where o.execucao_integracao_id is not distinct from p_execucao_id and o.id = c.id
    returning o.*
  )
  select u.id, u.lease_token, u.lease_expires_at,
    part.id, a.id, a.telefone, g.id, g.whatsapp_group_id
  from atualizada u
  join lateral (
    select part.id
    from public.participacoes_grupo part
    where part.execucao_integracao_id is not distinct from p_execucao_id and part.aluno_id = u.aluno_id
      and part.grupo_id = u.grupo_id
    order by part.created_at desc, part.id desc
    limit 1
  ) part on true
  join public.alunos a on a.id = u.aluno_id
  join public.grupos_whatsapp g on g.id = u.grupo_id;
end;
$function$;

CREATE OR REPLACE FUNCTION public.reivindicar_operacoes_grupo_whatsapp(p_worker_id uuid, p_limite integer DEFAULT 5, p_lease_segundos integer DEFAULT 120)
 RETURNS TABLE(operacao_id uuid, lease_token uuid, lease_expires_at timestamp with time zone, pagamento_id uuid, matricula_id uuid, aluno_id uuid, aluno_telefone text, grupo_id uuid, grupo_jid text, comprado_em timestamp with time zone, duracao_dias integer, turma_inicio_em timestamp with time zone, fuso_horario text)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_limite integer;
begin
  v_limite := magika_private.limite_worker_vinculado(p_worker_id,'inclusao');
  if p_worker_id is null then raise exception 'worker_id é obrigatório.'; end if;
  if p_limite is null or p_limite < 1 or p_limite > 50 then
    raise exception 'Limite deve estar entre 1 e 50.';
  end if;
  if p_lease_segundos is null or p_lease_segundos < 30 or p_lease_segundos > 900 then
    raise exception 'Lease deve estar entre 30 e 900 segundos.';
  end if;

  update public.operacoes_grupo_whatsapp as op
  set status = 'indeterminada',
      ultimo_erro = 'Lease expirado; resultado externo precisa ser reconciliado antes de nova tentativa.',
      worker_id = null,
      lease_token = null,
      lease_expires_at = null,
      updated_at = pg_catalog.now()
  where op.execucao_integracao_id is null and op.acao = 'adicionar'
    and op.status = 'processando'
    and op.lease_expires_at <= pg_catalog.now();

  return query
  with candidatos as (
    select o.id
    from public.operacoes_grupo_whatsapp o
    join public.pagamentos pg
      on pg.id = o.pagamento_id
     and pg.status = 'aprovado'
     and pg.duracao_dias_contratada > 0
    join public.matriculas m
      on m.id = o.matricula_id
     and m.aluno_id = o.aluno_id
     and m.status = 'ativa'
    join public.alunos al
      on al.id = o.aluno_id
     and nullif(btrim(al.telefone), '') is not null
    join public.grupos_whatsapp g
      on g.id = o.grupo_id
     and g.ativo = true
     and g.autorizado = true
     and g.disponivel_no_whatsapp = true
     and g.modo_operacao = 'operacao_controlada'
     and right(g.whatsapp_group_id, 5) = '@g.us'
    where o.execucao_integracao_id is null and o.acao = 'adicionar'
      and o.status in ('pendente','falha')
      and o.agendada_para <= pg_catalog.now()
      and o.tentativas < v_limite
      and not exists (select 1 from public.operacoes_grupo_whatsapp rem
        where rem.execucao_integracao_id is null and rem.aluno_id=o.aluno_id
          and rem.grupo_id=o.grupo_id and rem.acao='remover'
          and rem.status in ('processando','indeterminada'))
    order by o.agendada_para, o.created_at
    for update of o skip locked
    limit p_limite
  ),
  atualizadas as (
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
    from candidatos c
    where o.execucao_integracao_id is null and o.id = c.id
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
    pg.duracao_dias_contratada,
    t.inicio_em,
    t.fuso_horario
  from atualizadas a
  join public.alunos al on al.id = a.aluno_id
  join public.grupos_whatsapp g on g.id = a.grupo_id
  join public.pagamentos pg on pg.id = a.pagamento_id
  join public.matriculas m on m.id = a.matricula_id
  join public.turmas t on t.id = m.turma_id;
end;
$function$;

CREATE OR REPLACE FUNCTION public.reivindicar_remocoes_grupo_whatsapp(p_worker_id uuid, p_limite integer DEFAULT 5, p_lease_segundos integer DEFAULT 120)
 RETURNS TABLE(operacao_id uuid, lease_token uuid, lease_expires_at timestamp with time zone, participacao_id uuid, aluno_id uuid, aluno_telefone text, grupo_id uuid, grupo_jid text)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_limite integer;
begin
  v_limite := magika_private.limite_worker_vinculado(p_worker_id,'remocao');
  if p_worker_id is null then
    raise exception 'worker_id é obrigatório.';
  end if;
  if p_limite is null or p_limite < 1 or p_limite > 50 then
    raise exception 'Limite deve estar entre 1 e 50.';
  end if;
  if p_lease_segundos is null or p_lease_segundos < 30 or p_lease_segundos > 900 then
    raise exception 'Lease deve estar entre 30 e 900 segundos.';
  end if;

  update public.operacoes_grupo_whatsapp o
  set status = 'indeterminada',
      ultimo_erro = 'Lease de remoção expirado; consulte os participantes antes de reconciliar.',
      worker_id = null,
      lease_token = null,
      lease_expires_at = null,
      updated_at = pg_catalog.now()
  where o.execucao_integracao_id is null and o.acao = 'remover'
    and o.status = 'processando'
    and o.lease_expires_at <= pg_catalog.now();

  return query
  with candidatos as (
    select o.id
    from public.operacoes_grupo_whatsapp o
    join lateral (
      select p.id,p.status from public.participacoes_grupo p
      where p.execucao_integracao_id is null and p.aluno_id=o.aluno_id and p.grupo_id=o.grupo_id
      order by p.created_at desc,p.id desc limit 1
    ) pg on pg.status='remocao_pendente'
    join public.alunos a
      on a.id = o.aluno_id
     and nullif(btrim(a.telefone), '') is not null
    join public.grupos_whatsapp g
      on g.id = o.grupo_id
     and g.ativo = true
     and g.autorizado = true
     and g.disponivel_no_whatsapp = true
     and g.modo_operacao = 'operacao_controlada'
     and right(g.whatsapp_group_id, 5) = '@g.us'
    where o.execucao_integracao_id is null and o.acao = 'remover'
      and o.status in ('pendente','falha')
      and o.agendada_para <= pg_catalog.now()
      and o.tentativas < v_limite
      and not exists (
        select 1
        from public.periodos_acesso pa
        where pa.execucao_integracao_id is null and pa.aluno_id = o.aluno_id
          and pa.grupo_id = o.grupo_id
          and pa.status in ('ativo','agendado')
          and pa.termina_em > pg_catalog.now()
      )
      and not exists (select 1 from public.operacoes_grupo_whatsapp addop
        where addop.execucao_integracao_id is null and addop.aluno_id=o.aluno_id
          and addop.grupo_id=o.grupo_id and addop.acao='adicionar'
          and addop.status in ('pendente','processando','falha','indeterminada'))
    order by o.agendada_para, o.created_at
    for update of o skip locked
    limit p_limite
  ),
  atualizadas as (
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
    from candidatos c
    where o.execucao_integracao_id is null and o.id = c.id
    returning o.*
  )
  select
    a.id,
    a.lease_token,
    a.lease_expires_at,
    pg.id,
    al.id,
    al.telefone,
    g.id,
    g.whatsapp_group_id
  from atualizadas a
  join lateral (
    select p.id from public.participacoes_grupo p
    where p.execucao_integracao_id is null and p.aluno_id=a.aluno_id and p.grupo_id=a.grupo_id
    order by p.created_at desc,p.id desc limit 1
  ) pg on true
  join public.alunos al on al.id = a.aluno_id
  join public.grupos_whatsapp g on g.id = a.grupo_id;
end;
$function$;
CREATE FUNCTION public.consultar_operacao_participacao_worker(p_operacao_id uuid,p_worker_id uuid,p_lease_token uuid,p_finalidade text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE contexto jsonb;
BEGIN
  IF p_finalidade IS NULL OR p_finalidade NOT IN ('inclusao','remocao') THEN
    RAISE EXCEPTION 'Finalidade operacional indisponivel' USING ERRCODE='42501';
  END IF;
  PERFORM magika_private.limite_worker_vinculado(p_worker_id,p_finalidade);
  SELECT jsonb_build_object(
    'grupo_jid',g.whatsapp_group_id,
    'grupo_disponivel',g.ativo AND g.autorizado AND g.disponivel_no_whatsapp AND g.modo_operacao='operacao_controlada'
  ) || CASE WHEN p_finalidade='inclusao' THEN jsonb_build_object(
    'telefone',a.telefone,
    'periodo_origem_vigente',exists(
      SELECT 1 FROM public.periodos_acesso p
      WHERE p.id=o.periodo_origem_id AND p.aluno_id=o.aluno_id AND p.grupo_id=o.grupo_id
        AND p.execucao_integracao_id IS NULL AND p.status IN ('ativo','agendado')
        AND p.termina_em>clock_timestamp())
  ) ELSE jsonb_build_object(
    'remocao_pendente',(
      SELECT p.status='remocao_pendente' FROM public.participacoes_grupo p
      WHERE p.aluno_id=o.aluno_id AND p.grupo_id=o.grupo_id AND p.execucao_integracao_id IS NULL
      ORDER BY p.created_at DESC,p.id DESC LIMIT 1),
    'acesso_vigente',exists(
      SELECT 1 FROM public.periodos_acesso p
      WHERE p.aluno_id=o.aluno_id AND p.grupo_id=o.grupo_id AND p.execucao_integracao_id IS NULL
        AND p.status IN ('ativo','agendado') AND p.termina_em>clock_timestamp()),
    'concessao_pendente',exists(
      SELECT 1 FROM public.operacoes_grupo_whatsapp c
      WHERE c.aluno_id=o.aluno_id AND c.grupo_id=o.grupo_id AND c.execucao_integracao_id IS NULL
        AND c.acao='adicionar' AND c.status IN ('pendente','processando','falha','indeterminada'))
  ) END INTO contexto
  FROM public.operacoes_grupo_whatsapp o
  JOIN public.grupos_whatsapp g ON g.id=o.grupo_id AND g.execucao_integracao_id IS NULL
  JOIN public.alunos a ON a.id=o.aluno_id AND a.execucao_integracao_id IS NULL
  WHERE o.id=p_operacao_id AND o.worker_id=p_worker_id AND o.lease_token=p_lease_token
    AND o.execucao_integracao_id IS NULL AND o.status='processando' AND o.lease_expires_at>clock_timestamp()
    AND o.acao=CASE p_finalidade WHEN 'inclusao' THEN 'adicionar' ELSE 'remover' END;
  RETURN contexto;
END $$;
REVOKE ALL ON FUNCTION public.consultar_operacao_participacao_worker(uuid,uuid,uuid,text) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.consultar_operacao_participacao_worker(uuid,uuid,uuid,text) TO authenticated,service_role;

CREATE FUNCTION public.consultar_grupo_turma_worker(p_turma_id uuid,p_worker_id uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
  PERFORM magika_private.limite_worker_vinculado(p_worker_id,'criacao');
  RETURN (
    SELECT jsonb_build_object('id',g.id,'whatsapp_group_id',g.whatsapp_group_id)
    FROM public.turmas_grupos_whatsapp tg
    JOIN public.turmas t ON t.id=tg.turma_id AND t.execucao_integracao_id IS NULL
    JOIN public.grupos_whatsapp g ON g.id=tg.grupo_whatsapp_id AND g.execucao_integracao_id IS NULL
    WHERE tg.turma_id=p_turma_id AND tg.ativo AND g.ativo
  );
END $$;

CREATE FUNCTION public.consultar_correlacao_criacao_worker(p_operacao_id uuid,p_worker_id uuid,p_lease_token uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
  PERFORM magika_private.limite_worker_vinculado(p_worker_id,'criacao');
  RETURN (
    SELECT jsonb_build_object('referencia_criacao',o.referencia_criacao,'nome_enviado',o.nome_enviado)
    FROM public.operacoes_criacao_grupo_whatsapp o
    WHERE o.id=p_operacao_id AND o.worker_id=p_worker_id AND o.lease_token=p_lease_token
      AND o.execucao_integracao_id IS NULL AND o.status='processando'
      AND o.lease_expires_at>clock_timestamp() AND o.chamada_externa_iniciada_em IS NULL
  );
END $$;
REVOKE ALL ON FUNCTION public.consultar_grupo_turma_worker(uuid,uuid),
  public.consultar_correlacao_criacao_worker(uuid,uuid,uuid) FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.consultar_grupo_turma_worker(uuid,uuid),
  public.consultar_correlacao_criacao_worker(uuid,uuid,uuid) TO authenticated;

COMMIT;
