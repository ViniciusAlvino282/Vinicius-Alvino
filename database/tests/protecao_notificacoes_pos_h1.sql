BEGIN;
DO $ensaio$
DECLARE
  trabalhador uuid;
  titular uuid;
  alvo uuid;
  manual uuid;
  vencido uuid;
  lease uuid;
  ids uuid[];
  antes jsonb;
BEGIN
  IF current_database() !~ '^magika_adaptador_[a-f0-9]{8}$' OR session_user<>'postgres'
    OR EXISTS(SELECT 1 FROM pg_constraint WHERE conname='integracao_bloqueada') THEN RAISE EXCEPTION 'Somente clone'; END IF;
  SELECT v.worker_id,v.usuario_id INTO STRICT trabalhador,titular
  FROM magika_private.vinculos_workers_operacionais v
  JOIN public.sessoes_bot s ON s.id=v.sessao_id JOIN public.bots b ON b.id=s.bot_id
  WHERE v.finalidade='notificacao' AND b.habilitado_operacao AND v.revogado_em IS NULL;

  SELECT id,to_jsonb(n) INTO STRICT alvo,antes
  FROM public.notificacoes n WHERE chave_evento='fixture-legado-1';
  INSERT INTO public.notificacoes(aluno_id,grupo_id,periodo_acesso_id,tipo,canal,chave_evento,mensagem,agendada_para)
  SELECT aluno_id,grupo_id,periodo_acesso_id,'mensagem_manual','whatsapp','fixture-protecao-manual','Mensagem manual',now()-interval '2 days'
  FROM public.notificacoes WHERE id=alvo RETURNING id INTO manual;
  PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',titular)::text,true);
  SET LOCAL ROLE authenticated;
  SELECT array_agg(n.notificacao_id) INTO ids FROM public.reivindicar_notificacoes(100,trabalhador,240) n;
  RESET ROLE;
  IF alvo=ANY(coalesce(ids,'{}')) OR NOT (manual=ANY(coalesce(ids,'{}'))) THEN
    RAISE EXCEPTION 'Contrato de reivindicacao incorreto';
  END IF;
  IF NOT EXISTS(SELECT 1 FROM public.notificacoes n WHERE n.id=alvo AND n.status='cancelada'
      AND n.mensagem=antes->>'mensagem' AND n.tentativas=(antes->>'tentativas')::int AND n.enviada_em IS NULL
      AND n.dados->'obsolescencia_pos_h1'->>'motivo'='aviso_fora_da_vigencia') THEN RAISE EXCEPTION 'Auditoria da obsolescencia ausente'; END IF;
  -- Primeiro reivindicar um vencido com prova. Depois confirmar uma nova vigencia.
  INSERT INTO public.notificacoes(aluno_id,grupo_id,periodo_acesso_id,tipo,canal,chave_evento,mensagem,agendada_para)
  SELECT aluno_id,grupo_id,periodo_acesso_id,'acesso_vencido','whatsapp','fixture-protecao-vencido','Mensagem original',now()-interval '2 days'
  FROM public.notificacoes WHERE id=alvo RETURNING id INTO vencido;
  SET LOCAL ROLE authenticated;
  SELECT n.lease_token INTO STRICT lease FROM public.reivindicar_notificacoes(100,trabalhador,240) n WHERE n.notificacao_id=vencido;
  RESET ROLE;
  INSERT INTO public.periodos_acesso(aluno_id,grupo_id,inicio_em,termina_em,status)
  SELECT aluno_id,grupo_id,now(),now()+interval '10 days','ativo' FROM public.notificacoes WHERE id=vencido;
  SET LOCAL ROLE authenticated;
  IF public.iniciar_envio_notificacao(vencido,trabalhador,gen_random_uuid()) IS DISTINCT FROM false
    OR public.iniciar_envio_notificacao(vencido,trabalhador,lease) IS DISTINCT FROM false
    OR public.iniciar_envio_notificacao(vencido,trabalhador,lease) IS DISTINCT FROM false
  THEN RAISE EXCEPTION 'Vencido protegido iniciou envio'; END IF;
  RESET ROLE;
  IF NOT EXISTS(SELECT 1 FROM public.notificacoes WHERE id=vencido AND status='cancelada' AND tentativas=1
    AND envio_iniciado_em IS NULL AND dados->'obsolescencia_pos_h1'->>'motivo'='acesso_protegido')
  THEN RAISE EXCEPTION 'Renovacao nao preservou a tentativa e o marcador'; END IF;
  SELECT lease_token INTO STRICT lease FROM public.notificacoes WHERE id=manual;
  SET LOCAL ROLE authenticated;
  IF public.iniciar_envio_notificacao(manual,trabalhador,lease) IS DISTINCT FROM true
    OR public.iniciar_envio_notificacao(manual,trabalhador,lease) IS DISTINCT FROM false
  THEN RAISE EXCEPTION 'Inicio manual deixou de ser idempotente'; END IF;
  RESET ROLE;
  UPDATE public.notificacoes SET lease_expires_at=now()-interval '1 minute' WHERE id=manual;
  SET LOCAL ROLE authenticated;
  SELECT array_agg(n.notificacao_id) INTO ids FROM public.reivindicar_notificacoes(100,trabalhador,240) n;
  RESET ROLE;
  IF manual=ANY(coalesce(ids,'{}')) OR NOT EXISTS(
    SELECT 1 FROM public.notificacoes WHERE id=manual AND status='resultado_indeterminado'
      AND envio_iniciado_em IS NOT NULL AND tentativas=1 AND enviada_em IS NULL
  ) THEN RAISE EXCEPTION 'Inicio interrompido foi perdido ou reenviado'; END IF;
END $ensaio$;
ROLLBACK;
