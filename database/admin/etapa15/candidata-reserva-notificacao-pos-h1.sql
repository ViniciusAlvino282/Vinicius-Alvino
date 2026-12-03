BEGIN;
DO $$ BEGIN IF current_database() !~ '^magika_concorrencia_[a-f0-9]{10}$' OR session_user <> 'postgres'
THEN RAISE EXCEPTION 'Somente laboratorio'; END IF; END $$;

ALTER TABLE magika_private.tentativas_notificacao
 ADD COLUMN referencia_transporte text UNIQUE,
 ADD CONSTRAINT tentativa_referencia_formato CHECK(referencia_transporte IS NULL OR referencia_transporte ~ '^[A-F0-9]{32}$');

-- Reserva somente na transacao que ganha o marcador. Repeticao nao concede
-- novamente permissao de transporte, mesmo que a resposta anterior tenha se perdido.
CREATE FUNCTION public.reservar_envio_notificacao(p_notificacao_id uuid,p_worker_id uuid,p_lease_token uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE t magika_private.tentativas_notificacao%ROWTYPE;
BEGIN
 IF NOT public.iniciar_envio_notificacao(p_notificacao_id,p_worker_id,p_lease_token) THEN RETURN NULL; END IF;
 UPDATE magika_private.tentativas_notificacao a SET referencia_transporte=upper(replace(a.id::text,'-',''))
 FROM public.notificacoes n
 WHERE n.id=p_notificacao_id AND a.notificacao_id=n.id AND a.tentativa=n.tentativas
 AND a.worker_id=p_worker_id AND a.usuario_id=auth.uid() AND a.marcador=n.envio_iniciado_em
 AND n.worker_id=p_worker_id AND n.lease_token=p_lease_token AND a.referencia_transporte IS NULL
 RETURNING a.* INTO t;
 IF NOT FOUND THEN RAISE EXCEPTION 'Reserva sem tentativa correspondente' USING ERRCODE='42501'; END IF;
 RETURN jsonb_build_object('tentativaId',t.id,'notificacaoId',t.notificacao_id,'workerId',t.worker_id,
 'sessaoId',t.sessao_id,'messageId',t.referencia_transporte);
END $$;
REVOKE ALL ON FUNCTION public.reservar_envio_notificacao(uuid,uuid,uuid) FROM PUBLIC,anon,authenticated,service_role,magika_integracao,magika_integracao_api,magika_simulador;
GRANT EXECUTE ON FUNCTION public.reservar_envio_notificacao(uuid,uuid,uuid) TO authenticated;

CREATE FUNCTION magika_private.proteger_referencia_notificacao()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
 IF OLD.referencia_transporte IS NOT NULL AND NEW.referencia_transporte IS DISTINCT FROM OLD.referencia_transporte
 THEN RAISE EXCEPTION 'Referencia imutavel' USING ERRCODE='22023'; END IF;
 IF NEW.referencia_transporte IS NOT NULL AND NEW.retorno_local='retorno_registrado'
 AND NEW.identificador_externo IS DISTINCT FROM NEW.referencia_transporte
 THEN RAISE EXCEPTION 'Retorno divergente' USING ERRCODE='22023'; END IF;
 RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION magika_private.proteger_referencia_notificacao() FROM PUBLIC,anon,authenticated,service_role,magika_integracao,magika_integracao_api,magika_simulador;
CREATE TRIGGER proteger_referencia_notificacao BEFORE UPDATE ON magika_private.tentativas_notificacao
 FOR EACH ROW EXECUTE FUNCTION magika_private.proteger_referencia_notificacao();
COMMIT;
