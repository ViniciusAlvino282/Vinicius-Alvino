-- Fixture isolada; as datas sintéticas usam o relógio explícito do gerador.
BEGIN;
DO $teste$
DECLARE
 aluno constant uuid:='a8080000-0000-4000-8000-000000000001';
 grupo constant uuid:='a8080000-0000-4000-8000-000000000002';
 periodo constant uuid:='a8080000-0000-4000-8000-000000000003';
 marco constant uuid:='a8080000-0000-4000-8000-000000000004';
 outro constant uuid:='a8080000-0000-4000-8000-000000000005';
 renovacao constant uuid:='a8080000-0000-4000-8000-000000000006';
 ator constant uuid:='a8080000-0000-4000-8000-000000000007';
 dia constant date:='2031-06-18';
 agora constant timestamptz:='2031-06-18 12:00:00-03';
 fechamento constant timestamptz:='2031-06-18 20:00:00-03';
 op magika_private.marcos_oportunidades;
 fila public.notificacoes;
BEGIN
 INSERT INTO public.alunos(id,nome,telefone) VALUES(aluno,'Aluno M08','+558190012808');
 INSERT INTO public.grupos_whatsapp(id,nome,whatsapp_group_id,ativo,autorizado,disponivel_no_whatsapp,modo_operacao)
 VALUES(grupo,'Grupo M08','120363790900008008@g.us',true,true,true,'operacao_controlada');
 INSERT INTO public.periodos_acesso(id,aluno_id,grupo_id,inicio_em,termina_em,status)
 VALUES(periodo,aluno,grupo,'2031-06-16 08:00-03','2031-06-20 08:00-03','ativo');
 INSERT INTO magika_private.marcos_notificacao(id,nome,antecedencia_max,dias,ativo)
 VALUES(marco,'D2',7,ARRAY[2],true),(outro,'D2 duplicado',7,ARRAY[2],true);
 IF magika_private.marcos_materializar(agora)<>0 THEN RAISE EXCEPTION 'Ativo por padrão'; END IF;
 PERFORM magika_private.marcos_mudar_modo('marcos');
 IF magika_private.marcos_materializar(agora)<>1 OR magika_private.marcos_materializar(agora)<>0 THEN
  RAISE EXCEPTION 'Geração, sobreposição ou idempotência';
 END IF;
 SELECT * INTO STRICT op FROM magika_private.marcos_oportunidades WHERE marcos_oportunidades.dia='2031-06-18';
 SELECT * INTO STRICT fila FROM public.notificacoes WHERE id=op.notificacao_id;
 IF op.marco_id<>marco OR op.decisao->>'criterio'<>'mesma_mensagem_e_horario'
    OR fila.agendada_para<>'2031-06-18 08:00-03' OR op.encerra_em<>fechamento
    OR magika_private.marcos_bloqueio(op,fila,fechamento-interval '1 microsecond') IS NOT NULL
    OR magika_private.marcos_bloqueio(op,fila,fechamento)<>'janela_encerrada'
    OR magika_private.marcos_bloqueio(op,fila,fechamento+interval '1 day')<>'janela_encerrada' THEN
  RAISE EXCEPTION 'Janela ou decisão efetiva incorreta';
 END IF;
 UPDATE magika_private.marcos_notificacao SET mensagem_personalizada='Restam {dias_restantes} dias',revisao=revisao+1 WHERE id=outro;
 PERFORM magika_private.marcos_materializar(agora);
 IF NOT EXISTS (SELECT 1 FROM magika_private.marcos_oportunidades o WHERE o.notificacao_id=fila.id AND o.estado='conflito')
  OR (SELECT status FROM public.notificacoes WHERE id=fila.id)<>'cancelada' THEN
  RAISE EXCEPTION 'Mensagens incompatíveis não bloquearam a fila';
 END IF;
 UPDATE magika_private.marcos_notificacao SET ativo=false,excluido_em=clock_timestamp(),revisao=revisao+1 WHERE id=marco;
 PERFORM magika_private.marcos_materializar(agora);
 IF NOT EXISTS(SELECT 1 FROM magika_private.marcos_oportunidades o
  WHERE o.notificacao_id=fila.id AND o.marco_id=outro AND o.estado='materializada')
  OR NOT EXISTS(SELECT 1 FROM magika_private.marcos_oportunidades_historico h WHERE h.anterior->>'marco_id'=marco::text)
  OR (SELECT mensagem FROM public.notificacoes WHERE id=fila.id)<>'Restam 2 dias' THEN
  RAISE EXCEPTION 'Troca de vencedor perdeu a identidade, o histórico ou a mensagem';
 END IF;
 UPDATE magika_private.marcos_notificacao SET ativo=true,excluido_em=NULL,revisao=revisao+1 WHERE id=marco;
 UPDATE magika_private.marcos_notificacao SET ativo=false,revisao=revisao+1 WHERE id=outro;
 PERFORM magika_private.marcos_materializar(agora);
 IF (SELECT count(*) FROM public.notificacoes n WHERE n.aluno_id=aluno)<>1 THEN
  RAISE EXCEPTION 'Troca de vencedor criou segundo aviso';
 END IF;
 INSERT INTO public.periodos_acesso(id,aluno_id,grupo_id,inicio_em,termina_em,status,renovado_de)
 VALUES(renovacao,aluno,grupo,'2031-06-20 08:00-03','2031-06-21 08:00-03','agendado',periodo);
 IF EXISTS(SELECT 1 FROM magika_private.marcos_candidatos_operacionais(dia,agora)) THEN
  RAISE EXCEPTION 'Renovação contínua não recalculou vencimento';
 END IF;
 UPDATE public.periodos_acesso SET inicio_em='2031-06-21 07:00-03',termina_em='2031-06-23 09:00-03' WHERE id=renovacao;
 IF NOT EXISTS(SELECT 1 FROM magika_private.marcos_candidatos_operacionais(dia,agora) c WHERE c.periodo_id=periodo)
 OR EXISTS(SELECT 1 FROM magika_private.marcos_candidatos_operacionais(dia+3,'2031-06-21 08:00-03')) THEN
  RAISE EXCEPTION 'Período descontínuo alterou o episódio anterior ou incluiu o novo dia de início';
 END IF;
 UPDATE public.periodos_acesso SET status='cancelado' WHERE id=renovacao;
 IF EXISTS(SELECT 1 FROM magika_private.marcos_candidatos_operacionais(dia-2,'2031-06-16 12:00-03'))
 OR EXISTS(SELECT 1 FROM magika_private.marcos_candidatos_operacionais(dia+3,'2031-06-21 07:00-03')) THEN
  RAISE EXCEPTION 'Início ou D0 indevidos';
 END IF;
 PERFORM magika_private.marcos_materializar(fechamento);
 IF NOT EXISTS (SELECT 1 FROM magika_private.marcos_oportunidades o WHERE o.notificacao_id=fila.id AND o.motivo='janela_encerrada')
  OR NOT EXISTS (SELECT 1 FROM magika_private.marcos_oportunidades_historico h WHERE h.anterior->>'estado'='materializada') THEN
  RAISE EXCEPTION 'Encerramento não preservou histórico';
 END IF;
 -- Um marco previsto para amanhã deixa trilha mesmo se o gerador perder o dia inteiro.
 UPDATE magika_private.marcos_notificacao SET dias=ARRAY[1],revisao=revisao+1 WHERE id=marco;
 UPDATE public.periodos_acesso SET status='cancelado' WHERE id=renovacao;
 PERFORM magika_private.marcos_materializar(agora);
 IF NOT EXISTS(SELECT 1 FROM magika_private.marcos_oportunidades o
  WHERE o.aluno_id=aluno AND o.dia=date '2031-06-19' AND o.estado='prevista' AND o.notificacao_id IS NULL) THEN
  RAISE EXCEPTION 'Projeção conhecida para amanhã não registrada';
 END IF;
 PERFORM magika_private.marcos_materializar(agora+interval '2 days');
 IF NOT EXISTS(SELECT 1 FROM magika_private.marcos_oportunidades o
  WHERE o.aluno_id=aluno AND o.dia=date '2031-06-19' AND o.motivo='janela_encerrada' AND o.notificacao_id IS NULL) THEN
  RAISE EXCEPTION 'Dia perdido recuperado ou sem motivo';
 END IF;
 PERFORM magika_private.marcos_mudar_modo('pausado');
 IF magika_private.marcos_gerar_proximidade()<>0 OR NOT EXISTS(SELECT 1 FROM public.notificacoes WHERE id=fila.id) THEN
  RAISE EXCEPTION 'Pausa reativou legado ou apagou histórico';
 END IF;
 INSERT INTO auth.users(id) VALUES(ator);
 INSERT INTO magika_private.usuarios_perfis(usuario_id,perfil,ativo) VALUES(ator,'operador',true);
 PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',ator,'role','authenticated')::text,true);
 SET LOCAL ROLE authenticated;
 IF public.crm_marcos_notificacao_operacao((clock_timestamp() AT TIME ZONE 'America/Sao_Paulo')::date)->>'modo'<>'pausado' THEN
  RAISE EXCEPTION 'RPC operacional sem estado válido';
 END IF;
 RESET ROLE;
 UPDATE magika_private.usuarios_perfis SET ativo=false WHERE usuario_id=ator;
 SET LOCAL ROLE authenticated;
 BEGIN
  PERFORM public.crm_marcos_notificacao_operacao((clock_timestamp() AT TIME ZONE 'America/Sao_Paulo')::date);
  RAISE EXCEPTION 'Operador revogado conservou acesso';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 RESET ROLE;
END $teste$;
ROLLBACK;

-- RPCs reais da fila com fixture aberta à meia-noite civil; os pontos de
-- fechamento são injetados na oportunidade descartável, sem relógio de produção alternativo.
BEGIN;
DO $worker$
DECLARE
 a constant uuid:='a8090000-0000-4000-8000-000000000001';
 g constant uuid:='a8090000-0000-4000-8000-000000000002';
 p constant uuid:='a8090000-0000-4000-8000-000000000003';
 w constant uuid:='a8090000-0000-4000-8000-000000000004';
 civil date:=(now() AT TIME ZONE 'America/Sao_Paulo')::date;
 perto timestamptz:=(civil+2+time '15:00') AT TIME ZONE 'America/Sao_Paulo';
 limite timestamptz:=((civil+1)::timestamp) AT TIME ZONE 'America/Sao_Paulo';
 fila uuid; manual uuid; legado uuid; token uuid; r record;
BEGIN
 INSERT INTO public.alunos(id,nome,telefone) VALUES(a,'Worker sintético M08','+558190012809');
 INSERT INTO public.grupos_whatsapp(id,nome,whatsapp_group_id,ativo,autorizado,disponivel_no_whatsapp,modo_operacao)
 VALUES(g,'Grupo worker M08','120363790900008009@g.us',true,true,true,'operacao_controlada');
 INSERT INTO public.periodos_acesso(id,aluno_id,grupo_id,inicio_em,termina_em,status)
 VALUES(p,a,g,now()-interval '2 days',perto,'ativo');
 UPDATE magika_private.marcos_notificacao_horarios SET janela_ativa=false,horario_padrao='00:00';
 INSERT INTO magika_private.marcos_notificacao(nome,antecedencia_max,dias,ativo) VALUES('Worker',7,ARRAY[2],true);

 INSERT INTO public.notificacoes(aluno_id,grupo_id,periodo_acesso_id,canal,tipo,status,chave_evento,mensagem,agendada_para)
 VALUES(a,g,p,'whatsapp','acesso_proximo_vencimento','pendente','acesso_proximo_vencimento:'||p,'Legado',now())
 RETURNING id INTO legado;
 SELECT * INTO STRICT r FROM public.reivindicar_notificacoes(100,w,600) WHERE notificacao_id=legado;
 BEGIN
  PERFORM magika_private.marcos_mudar_modo('marcos');
  RAISE EXCEPTION 'Aceitou corte com lease legado em andamento';
 EXCEPTION WHEN object_not_in_prerequisite_state THEN NULL; END;
 IF NOT public.marcar_notificacao_com_falha(legado,'Falha de preparação sintética',0,w,r.lease_token) THEN
  RAISE EXCEPTION 'Falha legada não foi registrada';
 END IF;
 PERFORM magika_private.marcos_mudar_modo('marcos');
 IF (SELECT status FROM public.notificacoes WHERE id=legado)<>'cancelada' THEN RAISE EXCEPTION 'Legado não drenado'; END IF;

 IF (SELECT quantidade FROM public.gerar_notificacoes_automaticas() WHERE tipo='acesso_proximo_vencimento')<>1 THEN
  RAISE EXCEPTION 'Gerador público não materializou';
 END IF;
 SELECT notificacao_id INTO STRICT fila FROM magika_private.marcos_oportunidades WHERE aluno_id=a AND dia=civil;
 SELECT lease_token INTO STRICT token FROM public.reivindicar_notificacoes(100,w,600) WHERE notificacao_id=fila;
 UPDATE public.notificacoes SET lease_expires_at=now()-interval '1 second' WHERE id=fila;
 PERFORM * FROM public.reivindicar_notificacoes(100,w,600) WHERE notificacao_id=fila;
 IF NOT EXISTS(SELECT 1 FROM public.notificacoes n WHERE n.id=fila AND n.status='falha'
  AND n.lease_token IS NULL AND n.envio_iniciado_em IS NULL AND n.agendada_para>now()) THEN
  RAISE EXCEPTION 'Lease sem envio não recuperado dentro da janela';
 END IF;
 UPDATE public.notificacoes SET agendada_para=now() WHERE id=fila;
 SELECT lease_token INTO STRICT token FROM public.reivindicar_notificacoes(100,w,600) WHERE notificacao_id=fila;
 IF NOT public.marcar_notificacao_com_falha(fila,'Falha recuperável sintética',0,w,token) THEN
  RAISE EXCEPTION 'Falha recuperável não registrada';
 END IF;
 IF NOT EXISTS(SELECT 1 FROM public.notificacoes n WHERE n.id=fila AND n.status='falha' AND tentativas=2) THEN
  RAISE EXCEPTION 'Nova tentativa dentro da janela ausente';
 END IF;
 SELECT lease_token INTO STRICT token FROM public.reivindicar_notificacoes(100,w,600) WHERE notificacao_id=fila;
 UPDATE magika_private.marcos_oportunidades SET encerra_em=clock_timestamp()-interval '1 second' WHERE notificacao_id=fila;
 IF public.iniciar_envio_notificacao(fila,w,token) THEN RAISE EXCEPTION 'Iniciou após fechamento entre reserva e envio'; END IF;
 IF NOT public.marcar_notificacao_com_falha(fila,'Fechamento sintético',0,w,token) THEN
  RAISE EXCEPTION 'Fechamento não registrado';
 END IF;
 IF NOT EXISTS (SELECT 1 FROM public.notificacoes n WHERE n.id=fila AND n.status='cancelada') THEN
  RAISE EXCEPTION 'Retentativa depois do fechamento não encerrada';
 END IF;
 -- Uma nova transação teria uma oportunidade diferente. Reusa-se a fixture
 -- exclusivamente aqui para testar outra ramificação do contrato do worker.
 UPDATE public.notificacoes SET status='pendente',agendada_para=now() WHERE id=fila;
 UPDATE magika_private.marcos_oportunidades SET encerra_em=limite WHERE notificacao_id=fila;
 SELECT lease_token INTO STRICT token FROM public.reivindicar_notificacoes(100,w,600) WHERE notificacao_id=fila;
 IF NOT public.iniciar_envio_notificacao(fila,w,token) THEN RAISE EXCEPTION 'Marca de envio recusada dentro da janela'; END IF;
 UPDATE magika_private.marcos_oportunidades SET encerra_em=clock_timestamp()-interval '1 second' WHERE notificacao_id=fila;
 IF NOT public.marcar_notificacao_indeterminada(fila,'Transporte simulado sem confirmação',w,token) THEN
  RAISE EXCEPTION 'Reconciliação bloqueada depois da janela';
 END IF;
 PERFORM magika_private.marcos_materializar(clock_timestamp());
 IF EXISTS(SELECT 1 FROM public.reivindicar_notificacoes(100,w,600) WHERE notificacao_id=fila) THEN
  RAISE EXCEPTION 'Indeterminada voltou à fila';
 END IF;
 IF NOT EXISTS (SELECT 1 FROM magika_private.marcos_oportunidades_historico
  WHERE posterior->>'notificacao_id'=fila::text AND posterior->>'status'='resultado_indeterminado') THEN
  RAISE EXCEPTION 'Histórico de tentativas ausente';
 END IF;
 -- Uma renovação com novo ID não contorna evidência enviada ou indeterminada do legado.
 FOR r IN SELECT * FROM (VALUES ('enviada','a8090000-0000-4000-8000-000000000011'::uuid),
  ('resultado_indeterminado','a8090000-0000-4000-8000-000000000012'::uuid)) dados(estado,periodo) LOOP
  UPDATE public.periodos_acesso SET status='cancelado' WHERE aluno_id=a AND grupo_id=g;
  INSERT INTO public.periodos_acesso(id,aluno_id,grupo_id,inicio_em,termina_em,status)
  VALUES(r.periodo,a,g,now()-interval '2 days',perto,'ativo');
  UPDATE public.notificacoes SET status=r.estado,envio_iniciado_em=now(),periodo_acesso_id=NULL,
   enviada_em=CASE WHEN r.estado='enviada' THEN now() END WHERE id=legado;
  -- Remove apenas a fixture anterior da disputa com uma data sintética distinta.
  UPDATE magika_private.marcos_oportunidades SET dia=civil-1 WHERE notificacao_id=fila;
  PERFORM magika_private.marcos_materializar(clock_timestamp());
  IF NOT EXISTS(SELECT 1 FROM magika_private.marcos_oportunidades o
   WHERE o.aluno_id=a AND o.dia=civil AND o.motivo='aviso_legado' AND o.notificacao_id IS NULL) THEN
   RAISE EXCEPTION 'Legado % perdeu a proteção no corte', r.estado;
  END IF;
  DELETE FROM magika_private.marcos_oportunidades o WHERE o.aluno_id=a AND o.dia=civil;
 END LOOP;
 INSERT INTO public.notificacoes(aluno_id,grupo_id,canal,tipo,status,chave_evento,mensagem,agendada_para)
 VALUES(a,g,'whatsapp','mensagem_manual','pendente','m08:manual','Manual sintética',now()) RETURNING id INTO manual;
 SELECT lease_token INTO STRICT token FROM public.reivindicar_notificacoes(100,w,600) WHERE notificacao_id=manual;
 IF NOT public.iniciar_envio_notificacao(manual,w,token) THEN RAISE EXCEPTION 'Notificação manual afetada'; END IF;
END $worker$;
ROLLBACK;

-- Duas coberturas separadas no mesmo dia mantêm uma só oportunidade.
BEGIN;
DO $reinicio$
DECLARE
 aluno constant uuid:='a8120000-0000-4000-8000-000000000001';
 grupo constant uuid:='a8120000-0000-4000-8000-000000000002';
 periodo constant uuid:='a8120000-0000-4000-8000-000000000003';
 hoje constant date:='2031-06-18';
 aviso uuid;
BEGIN
 INSERT INTO public.alunos(id,nome,telefone) VALUES(aluno,'Reinício sintético M08','+558190012812');
 INSERT INTO public.grupos_whatsapp(id,nome,whatsapp_group_id,ativo,autorizado,disponivel_no_whatsapp,modo_operacao)
 VALUES(grupo,'Grupo reinício M08','120363790900008012@g.us',true,true,true,'operacao_controlada');
 INSERT INTO public.periodos_acesso(id,aluno_id,grupo_id,inicio_em,termina_em,status)
 VALUES(periodo,aluno,grupo,'2031-06-15 08:00-03','2031-06-20 08:00-03','ativo');
 INSERT INTO magika_private.marcos_notificacao(nome,antecedencia_max,dias,ativo)
 VALUES('Reinício M08',7,ARRAY[2],true);
 PERFORM magika_private.marcos_mudar_modo('marcos');
 IF magika_private.marcos_materializar('2031-06-18 09:00-03')<>1 THEN RAISE EXCEPTION 'Primeira oportunidade ausente'; END IF;
 SELECT notificacao_id INTO STRICT aviso FROM magika_private.marcos_oportunidades o WHERE o.aluno_id=aluno AND o.dia=hoje;
 UPDATE public.periodos_acesso SET termina_em='2031-06-18 11:00-03',status='vencido' WHERE id=periodo;
 INSERT INTO public.periodos_acesso(aluno_id,grupo_id,inicio_em,termina_em,status)
 VALUES(aluno,grupo,'2031-06-18 13:00-03','2031-06-20 18:00-03','ativo');
 IF EXISTS(SELECT 1 FROM magika_private.marcos_candidatos_operacionais(hoje,'2031-06-18 14:00-03',aluno,grupo)) THEN
  RAISE EXCEPTION 'Reinício depois de interrupção entrou na janela do dia de início';
 END IF;
 IF magika_private.marcos_materializar('2031-06-18 14:00-03')<>0 OR NOT EXISTS(
  SELECT 1 FROM magika_private.marcos_oportunidades o
  WHERE o.aluno_id=aluno AND o.grupo_id=grupo AND o.dia=hoje AND o.notificacao_id=aviso
 ) THEN RAISE EXCEPTION 'Reinício no mesmo dia mudou a identidade operacional'; END IF;
 IF (SELECT count(*) FROM public.notificacoes n WHERE n.aluno_id=aluno)<>1 THEN
  RAISE EXCEPTION 'Reinício abriu segundo aviso';
 END IF;
END $reinicio$;
ROLLBACK;
