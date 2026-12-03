BEGIN;
DO $$ BEGIN IF current_database() !~ '^magika_concorrencia_[a-f0-9]{10}$' OR session_user <> 'postgres'
THEN RAISE EXCEPTION 'Somente laboratorio'; END IF; END $$;
-- O digest registra o conteudo local observado, nao prova autenticidade externa.
CREATE FUNCTION public.registrar_evidencia_journal_notificacao(p_tentativa_id uuid,p_worker_id uuid,p_lease_token uuid,p_message_id text,p_fase text,p_digest text,p_observado_em timestamptz)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE t magika_private.tentativas_notificacao%ROWTYPE; e magika_private.evidencias_notificacao%ROWTYPE;
BEGIN
 PERFORM magika_private.limite_worker_vinculado(p_worker_id,'notificacao');
 IF p_fase IS NULL OR p_fase NOT IN ('preparada','retorno_local') OR p_digest IS NULL OR p_digest !~ '^[a-f0-9]{64}$' OR p_observado_em IS NULL OR NOT isfinite(p_observado_em)
 THEN RAISE EXCEPTION 'Evidencia invalida' USING ERRCODE='22023'; END IF;
 SELECT a.* INTO t FROM magika_private.tentativas_notificacao a JOIN public.notificacoes n ON n.id=a.notificacao_id
 JOIN magika_private.vinculos_workers_operacionais v ON v.worker_id=a.worker_id AND v.sessao_id=a.sessao_id AND v.usuario_id=a.usuario_id
 WHERE a.id=p_tentativa_id AND a.usuario_id=auth.uid() AND a.worker_id=p_worker_id AND a.referencia_transporte=p_message_id
 AND n.execucao_integracao_id IS NULL AND n.status='processando' AND n.tentativas=a.tentativa AND n.envio_iniciado_em=a.marcador
 AND n.worker_id=p_worker_id AND n.lease_token=p_lease_token AND n.lease_expires_at>clock_timestamp() FOR UPDATE OF n;
 IF NOT FOUND THEN RAISE EXCEPTION 'Tentativa ou lease divergente' USING ERRCODE='42501'; END IF;
 IF p_fase='retorno_local' AND NOT EXISTS(SELECT 1 FROM magika_private.evidencias_notificacao WHERE tentativa_id=t.id AND origem='journal_worker' AND fase='preparada' AND observado_em<=p_observado_em)
 THEN RAISE EXCEPTION 'Preparacao ausente' USING ERRCODE='22023'; END IF;
 INSERT INTO magika_private.evidencias_notificacao(tentativa_id,autor_id,origem,fase,referencia_transporte,digest,observado_em)
 VALUES(t.id,auth.uid(),'journal_worker',p_fase,t.referencia_transporte,p_digest,p_observado_em)
 ON CONFLICT(tentativa_id,origem,fase,digest) DO NOTHING;
 SELECT * INTO e FROM magika_private.evidencias_notificacao WHERE tentativa_id=t.id AND origem='journal_worker' AND fase=p_fase AND digest=p_digest;
 IF e.autor_id IS DISTINCT FROM auth.uid() OR e.observado_em IS DISTINCT FROM p_observado_em OR e.referencia_transporte IS DISTINCT FROM p_message_id
 THEN RAISE EXCEPTION 'Evidencia divergente' USING ERRCODE='22023'; END IF;
 RETURN e.id;
END $$;
REVOKE ALL ON FUNCTION public.registrar_evidencia_journal_notificacao(uuid,uuid,uuid,text,text,text,timestamptz) FROM PUBLIC,anon,authenticated,service_role,magika_integracao,magika_integracao_api,magika_simulador;
GRANT EXECUTE ON FUNCTION public.registrar_evidencia_journal_notificacao(uuid,uuid,uuid,text,text,text,timestamptz) TO authenticated;
-- Cada fase do journal e imutavel: um digest divergente nao substitui a evidencia.
CREATE UNIQUE INDEX evidencia_journal_fase_unica ON magika_private.evidencias_notificacao(tentativa_id,fase) WHERE origem='journal_worker';
COMMIT;
