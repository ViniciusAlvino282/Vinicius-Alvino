begin;

CREATE OR REPLACE FUNCTION public.recuperar_jid_criacao_whatsapp(p_operacao_id uuid, p_executor_id uuid, p_ambiente text, p_journal jsonb, p_triagem jsonb)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  op public.operacoes_criacao_grupo_whatsapp%rowtype;
  jid text := p_journal->>'jid';
  decisao text;
begin
  select * into strict op from public.operacoes_criacao_grupo_whatsapp where execucao_integracao_id is null and id=p_operacao_id;
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(op.turma_id::text, 0));
  select * into strict op from public.operacoes_criacao_grupo_whatsapp where execucao_integracao_id is null and id=p_operacao_id for update;
  if jsonb_typeof(p_triagem) is distinct from 'object' or octet_length(p_triagem::text)>32768
    or (p_journal is not null and (jsonb_typeof(p_journal)<>'object' or octet_length(p_journal::text)>2048))
    then raise exception 'Contrato de investigacao invalido.'; end if;

  if op.ambiente_criacao is not null and op.ambiente_criacao is distinct from p_ambiente then
    decisao := 'ambiente_divergente';
  elsif op.chamada_externa_iniciada_em is null then decisao := 'sem_marcador';
  elsif p_journal is null then
    decisao := case when op.whatsapp_group_jid is not null and op.status in ('indeterminada','concluida')
      then 'jid_preexistente' else 'sem_evidencia_determinante' end;
  elsif op.referencia_criacao is null or p_journal->'versao' is distinct from '1'::jsonb
    or p_journal->>'operacaoId' is distinct from op.id::text
    or p_journal->>'turmaId' is distinct from op.turma_id::text
    or p_journal->>'referencia' is distinct from op.referencia_criacao
    or p_journal->>'nome' is distinct from op.nome_enviado
    or p_journal->>'conta' is distinct from op.conta_criacao
    or p_journal->>'ambiente' is distinct from op.ambiente_criacao
    or p_journal->>'recebidoEm' is null
    or jid is null or jid !~ '^[0-9]+(-[0-9]+)?@g[.]us$' then decisao := 'journal_divergente';
  elsif op.whatsapp_group_jid is not null and op.whatsapp_group_jid <> jid then decisao := 'jid_divergente';
  elsif op.status not in ('indeterminada','processando','grupo_criado','concluida')
    or (op.status in ('processando','grupo_criado') and op.lease_expires_at > clock_timestamp()) then
    decisao := 'operacao_nao_recuperavel';
  elsif op.status = 'concluida' then decisao := 'jid_ja_persistido';
  else
    perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(jid, 17));
    if exists (select 1 from public.operacoes_criacao_grupo_whatsapp o
      where o.id <> op.id and o.whatsapp_group_jid = jid)
      or exists (select 1 from public.grupos_whatsapp g where g.whatsapp_group_id = jid
        and (g.turma_id is not null and g.turma_id <> op.turma_id or exists (
          select 1 from public.turmas_grupos_whatsapp t where t.grupo_whatsapp_id=g.id and t.turma_id<>op.turma_id)))
      or exists (select 1 from public.turmas_grupos_whatsapp t join public.grupos_whatsapp g on g.id=t.grupo_whatsapp_id
        where t.turma_id=op.turma_id and t.ativo and g.whatsapp_group_id is distinct from jid) then
      decisao := 'vinculo_incompativel';
    else
      update public.operacoes_criacao_grupo_whatsapp set status='indeterminada', whatsapp_group_jid=jid,
        worker_id=null, lease_token=null, lease_expires_at=null where id=op.id;
      decisao := case when op.whatsapp_group_jid is null then 'jid_recuperado' else 'jid_ja_persistido' end;
    end if;
  end if;
  insert into public.investigacoes_criacao_whatsapp(operacao_id,executor_id,ambiente,referencia,resultado,evidencias)
  values(op.id,p_executor_id,p_ambiente,op.referencia_criacao,decisao,
    jsonb_build_object('triagem',p_triagem,'origem',case when p_journal is not null then 'journal_validado_pelo_executor' end,
      'jid',case when decisao in ('jid_recuperado','jid_ja_persistido') then jid end));
  return decisao;
end $function$;

CREATE OR REPLACE FUNCTION public.reconciliar_criacao_grupo_whatsapp(p_operacao_id uuid, p_grupo_encontrado boolean, p_whatsapp_group_jid text, p_resultado jsonb)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
  where execucao_integracao_id is null and id=p_operacao_id;

  if not found or v_op.status <> 'indeterminada' then
    raise exception 'Somente criacoes indeterminadas podem ser reconciliadas.';
  end if;

  -- Mantem a mesma ordem de locks da reserva: turma primeiro, operacao depois.
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(v_op.turma_id::text, 0)
  );

  select * into v_op
  from public.operacoes_criacao_grupo_whatsapp
  where execucao_integracao_id is null and id=p_operacao_id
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
    where execucao_integracao_id is null and id=p_operacao_id;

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
  where execucao_integracao_id is null and id=p_operacao_id;

  v_grupo_id := public.confirmar_criacao_grupo_whatsapp(
    p_operacao_id,
    v_worker,
    v_token,
    p_resultado
  );

  return 'grupo_confirmado:' || v_grupo_id::text;
end;
$function$;

CREATE OR REPLACE FUNCTION public.reconciliar_criacao_grupo_whatsapp_multipla(p_operacao_id uuid, p_resultado jsonb)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
  select o.turma_id into strict turma from public.operacoes_criacao_grupo_whatsapp o where o.execucao_integracao_id is null and o.id=p_operacao_id;
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(turma::text, 0));
  perform pg_catalog.set_config('magika.reconciliacao_multipla', p_operacao_id::text, true);
  update public.operacoes_criacao_grupo_whatsapp o
  set status = 'grupo_criado', whatsapp_group_jid = grupo_jid, worker_id = worker,
    lease_token = token, lease_expires_at = pg_catalog.clock_timestamp() + interval '2 minutes'
  where o.execucao_integracao_id is null and o.id=p_operacao_id and o.status = 'indeterminada'
    and o.whatsapp_group_jid = grupo_jid
    and exists (select 1 from public.participantes_criacao_grupo_whatsapp p where p.operacao_criacao_id = o.id);
  if not found then raise exception 'Operacao multipla indeterminada ou JID registrado nao correspondem.'; end if;
  perform pg_catalog.set_config('magika.reconciliacao_multipla', '', true);
  return public.confirmar_criacao_grupo_whatsapp_multipla(p_operacao_id, worker, token, p_resultado);
end $function$;

CREATE OR REPLACE FUNCTION public.reconciliar_inclusao_grupo_whatsapp(p_operacao_id uuid, p_membro_encontrado boolean, p_resultado_consulta jsonb DEFAULT '{}'::jsonb, p_observacao text DEFAULT NULL::text)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  op public.operacoes_grupo_whatsapp%rowtype;
begin
  select * into strict op from public.operacoes_grupo_whatsapp where execucao_integracao_id is null and id=p_operacao_id and acao='adicionar';
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(op.aluno_id::text||':'||op.grupo_id::text,0));
  select * into strict op from public.operacoes_grupo_whatsapp where execucao_integracao_id is null and id=p_operacao_id for update;
  if op.mutacao_inicio_em is not null then
    if op.mutacao_reconciliada_em is not null then return op.status; end if;
    if op.status<>'indeterminada' then raise exception 'Inclusao iniciada ainda nao esta em reconciliacao.'; end if;
    if not public.evidencia_mutacao_whatsapp_valida(op,p_membro_encontrado,p_resultado_consulta) then
      update public.operacoes_grupo_whatsapp set resultado=coalesce(resultado,'{}') || jsonb_build_object(
        'bloqueio_reconciliacao',jsonb_build_object('em',clock_timestamp(),'motivo',
          case when op.mutacao_retorno_em is null then 'termino_externo_nao_comprovado'
            else 'consulta_inconclusiva_ou_incompativel' end))
      where id=op.id;
      return 'indeterminada';
    end if;

    if p_membro_encontrado and (
      op.tipo_concessao='reinsercao'
      or (op.tipo_concessao='renovacao' and exists(select 1 from public.periodos_acesso p
        where p.pagamento_id=op.pagamento_id and p.aluno_id=op.aluno_id and p.grupo_id=op.grupo_id))
    ) and not coalesce(public.inclusao_elegivel_para_mutacao(op),false) then
      update public.operacoes_grupo_whatsapp set resultado=coalesce(resultado,'{}') ||
        jsonb_build_object('efeito_externo_sem_vigencia',p_resultado_consulta),
        ultimo_erro='Inclusao externa comprovada sem vigencia; reconciliacao operacional necessaria.'
      where id=op.id;
      return 'indeterminada';
    end if;
    update public.operacoes_grupo_whatsapp set mutacao_reconciliada_em=clock_timestamp() where id=op.id;
  end if;
  return public.reconciliar_inclusao_grupo_whatsapp_legado(p_operacao_id,p_membro_encontrado,p_resultado_consulta,p_observacao);
end $function$;

CREATE OR REPLACE FUNCTION public.reconciliar_inclusao_grupo_whatsapp_legado(p_operacao_id uuid, p_membro_encontrado boolean, p_resultado_consulta jsonb DEFAULT '{}'::jsonb, p_observacao text DEFAULT NULL::text)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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

  select * into v_op from public.operacoes_grupo_whatsapp where execucao_integracao_id is null and id=p_operacao_id;
  if not found or v_op.acao <> 'adicionar' then
    raise exception 'Operacao de inclusao nao encontrada.';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(v_op.aluno_id::text || ':' || v_op.grupo_id::text, 0)
  );

  select * into v_op
  from public.operacoes_grupo_whatsapp
  where execucao_integracao_id is null and id=p_operacao_id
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

CREATE OR REPLACE FUNCTION public.reconciliar_remocao_grupo_whatsapp(p_operacao_id uuid, p_membro_encontrado boolean, p_resultado_consulta jsonb DEFAULT '{}'::jsonb, p_observacao text DEFAULT NULL::text)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  op public.operacoes_grupo_whatsapp%rowtype;
  compensacao uuid;
  periodo uuid;
  pendencia text;
begin
  select * into strict op from public.operacoes_grupo_whatsapp where execucao_integracao_id is null and id=p_operacao_id and acao='remover';
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(op.aluno_id::text||':'||op.grupo_id::text,0));
  select * into strict op from public.operacoes_grupo_whatsapp where execucao_integracao_id is null and id=p_operacao_id for update;
  if op.mutacao_inicio_em is null then
    return public.reconciliar_remocao_grupo_whatsapp_legado(p_operacao_id,p_membro_encontrado,p_resultado_consulta,p_observacao);
  end if;
  if op.mutacao_reconciliada_em is not null or op.status='concluida' then return op.status; end if;
  if op.status<>'indeterminada' then raise exception 'Remocao iniciada ainda nao esta em reconciliacao.'; end if;
  if not public.evidencia_mutacao_whatsapp_valida(op,p_membro_encontrado,p_resultado_consulta) then
    update public.operacoes_grupo_whatsapp set resultado=coalesce(resultado,'{}') || jsonb_build_object(
      'bloqueio_reconciliacao',jsonb_build_object('em',clock_timestamp(),'motivo',
        case when op.mutacao_retorno_em is null then 'termino_externo_nao_comprovado'
          else 'consulta_inconclusiva_ou_incompativel' end))
    where id=op.id;
    return 'indeterminada';
  end if;

  update public.operacoes_grupo_whatsapp set
    status=case when p_membro_encontrado then 'cancelada' else 'concluida' end,
    mutacao_reconciliada_em=clock_timestamp(),
    concluido_em=case when not p_membro_encontrado then clock_timestamp() else null end,
    worker_id=null,lease_token=null,lease_expires_at=null,ultimo_erro=null,updated_at=clock_timestamp(),
    resultado=coalesce(resultado,'{}') || jsonb_build_object('reconciliacao_mutacao',p_resultado_consulta)
  where id=op.id;

  update public.participacoes_grupo set
    status=case when p_membro_encontrado then 'membro' else 'removido' end,
    saiu_em=case when p_membro_encontrado then null else coalesce(saiu_em,clock_timestamp()) end
  where aluno_id=op.aluno_id and grupo_id=op.grupo_id;

  if p_membro_encontrado then return 'cancelada'; end if;

  if not exists(select 1 from public.alunos a where a.id=op.aluno_id
      and public.pn_cadastrado_elegivel(a.telefone)=op.mutacao_pn) then
    pendencia:='identidade_atual_divergente';
  elsif not exists(select 1 from public.grupos_whatsapp g where g.id=op.grupo_id
      and g.ativo and g.autorizado and g.disponivel_no_whatsapp and g.modo_operacao='operacao_controlada') then
    pendencia:='grupo_indisponivel';
  elsif exists(select 1 from public.operacoes_grupo_whatsapp o where o.aluno_id=op.aluno_id and o.grupo_id=op.grupo_id
      and o.id<>op.id and o.status in ('processando','indeterminada')) then
    pendencia:='operacao_incompativel';
  else
    select o.id into compensacao from public.operacoes_grupo_whatsapp o
    where o.aluno_id=op.aluno_id and o.grupo_id=op.grupo_id and o.acao='adicionar'
      and o.status in ('pendente','falha') and o.agendada_para<=clock_timestamp()
      and o.compensacao_remocao_id is null and public.inclusao_elegivel_para_mutacao(o)
    order by case when o.pagamento_id is not null then 0 else 1 end,o.created_at,o.id limit 1 for update;

    if compensacao is null then
      select p.id into periodo from public.periodos_acesso p
      where p.aluno_id=op.aluno_id and p.grupo_id=op.grupo_id and p.status in ('ativo','agendado')
        and p.termina_em>clock_timestamp()
      order by public.periodo_vigente_para_reinsercao(p,pg_catalog.clock_timestamp()) desc,
        case when p.inicio_em>clock_timestamp() then p.inicio_em end nulls first,p.termina_em desc,p.id limit 1;
      if periodo is not null and exists(select 1 from public.participacoes_grupo p where p.aluno_id=op.aluno_id
           and p.grupo_id=op.grupo_id and p.status='removido') then
        select r.operacao_id into strict compensacao from public.solicitar_reinsercao_grupo_whatsapp(
          op.aluno_id,op.grupo_id,periodo,op.id) r;
      else
        pendencia:='sem_acesso_ou_concessao_elegivel';
      end if;
    end if;
  end if;

  if compensacao is not null then
    update public.operacoes_grupo_whatsapp set compensacao_remocao_id=op.id where id=compensacao;
  end if;
  update public.operacoes_grupo_whatsapp set compensacao_operacao_id=compensacao,
    resultado=coalesce(resultado,'{}') || jsonb_build_object('compensacao',jsonb_build_object(
      'operacao_id',compensacao,'motivo',pendencia,'em',clock_timestamp()))
  where id=op.id;
  return 'concluida';
end $function$;

CREATE OR REPLACE FUNCTION public.reconciliar_remocao_grupo_whatsapp_legado(p_operacao_id uuid, p_membro_encontrado boolean, p_resultado_consulta jsonb DEFAULT '{}'::jsonb, p_observacao text DEFAULT NULL::text)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_op public.operacoes_grupo_whatsapp%rowtype;
  v_worker uuid := pg_catalog.gen_random_uuid();
  v_token uuid := pg_catalog.gen_random_uuid();
  v_bloqueio_concessao boolean;
  v_acesso_vigente boolean;
  v_resultado jsonb;
  v_historico jsonb;
  v_evento jsonb;
begin
  if p_membro_encontrado is null then
    raise exception 'Informe explicitamente se o aluno foi encontrado no grupo.';
  end if;
  if p_resultado_consulta is null
     or pg_catalog.jsonb_typeof(p_resultado_consulta) <> 'object'
     or coalesce((p_resultado_consulta->>'consulta_conclusiva')::boolean, false) is not true then
    raise exception 'A reconciliacao exige uma consulta conclusiva de participantes.';
  end if;

  select * into v_op
  from public.operacoes_grupo_whatsapp
  where execucao_integracao_id is null and id=p_operacao_id;

  if not found or v_op.acao <> 'remover' then
    raise exception 'Operação de remoção não encontrada.';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(v_op.aluno_id::text || ':' || v_op.grupo_id::text, 0)
  );

  select * into v_op
  from public.operacoes_grupo_whatsapp
  where execucao_integracao_id is null and id=p_operacao_id
  for update;

  if not found or v_op.acao <> 'remover' or v_op.status <> 'indeterminada' then
    raise exception 'Somente operações de remoção indeterminadas podem ser reconciliadas.';
  end if;

  v_resultado := case
    when pg_catalog.jsonb_typeof(v_op.resultado) = 'object' then v_op.resultado
    else pg_catalog.jsonb_build_object('resultado_anterior', v_op.resultado)
  end;
  v_historico := case
    when pg_catalog.jsonb_typeof(v_resultado->'reconciliacoes') = 'array'
      then v_resultado->'reconciliacoes'
    else '[]'::jsonb
  end;
  v_evento := pg_catalog.jsonb_build_object(
    'registrada_em', pg_catalog.now(),
    'membro_encontrado', p_membro_encontrado,
    'consulta', p_resultado_consulta,
    'observacao', p_observacao
  );
  v_resultado := v_resultado || pg_catalog.jsonb_build_object(
    'reconciliacoes', v_historico || pg_catalog.jsonb_build_array(v_evento)
  );

  select exists (
    select 1 from public.periodos_acesso pa
    where pa.aluno_id = v_op.aluno_id
      and pa.grupo_id = v_op.grupo_id
      and pa.status in ('ativo','agendado')
      and pa.termina_em > pg_catalog.now()
  ) into v_acesso_vigente;

  select exists (
    select 1 from public.operacoes_grupo_whatsapp addop
    where addop.aluno_id = v_op.aluno_id
      and addop.grupo_id = v_op.grupo_id
      and addop.acao = 'adicionar'
      and addop.status in ('pendente','processando','falha','indeterminada')
  ) into v_bloqueio_concessao;

  if v_acesso_vigente or v_bloqueio_concessao then
    update public.operacoes_grupo_whatsapp
    set status = 'cancelada',
        ultimo_erro = left(coalesce(p_observacao,
          'Remoção cancelada durante reconciliação: existe acesso ou concessão pendente.'), 2000),
        resultado = v_resultado,
        worker_id = null,
        lease_token = null,
        lease_expires_at = null,
        updated_at = pg_catalog.now()
    where id = v_op.id;

    update public.participacoes_grupo
    set status = case
          when p_membro_encontrado then 'membro'
          else 'pendente'
        end,
        saiu_em = case
          when p_membro_encontrado then null
          else coalesce(saiu_em, pg_catalog.now())
        end
    where id = (
      select part.id
      from public.participacoes_grupo part
      where part.aluno_id = v_op.aluno_id
        and part.grupo_id = v_op.grupo_id
      order by part.created_at desc, part.id desc
      limit 1
    )
      and status = 'remocao_pendente';

    return 'cancelada';
  end if;

  if p_membro_encontrado then
    update public.operacoes_grupo_whatsapp
    set status = 'pendente',
        agendada_para = pg_catalog.now(),
        ultimo_erro = left(coalesce(p_observacao,
          'Reconciliação: participante ainda está no grupo; remoção pode ser tentada novamente.'), 2000),
        resultado = v_resultado,
        worker_id = null,
        lease_token = null,
        lease_expires_at = null,
        updated_at = pg_catalog.now()
    where id = v_op.id;
    return 'pendente';
  end if;

  update public.operacoes_grupo_whatsapp
  set status = 'processando',
      worker_id = v_worker,
      lease_token = v_token,
      lease_expires_at = pg_catalog.now() + interval '2 minutes',
      iniciado_em = pg_catalog.now(),
      resultado = v_resultado,
      ultimo_erro = null,
      updated_at = pg_catalog.now()
  where id = v_op.id;

  perform public.confirmar_remocao_grupo_whatsapp(
    v_op.id, v_worker, v_token, null,
    v_resultado || pg_catalog.jsonb_build_object(
      'membro_ausente_confirmado', true,
      'reconciliacao', true
    )
  );

  return 'concluida';
end;
$function$;

commit;
