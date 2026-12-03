BEGIN;
DO $$ BEGIN IF current_database() !~ '^magika_concorrencia_[a-f0-9]{10}$' OR session_user <> 'postgres'
THEN RAISE EXCEPTION 'Somente laboratorio'; END IF; END $$;

-- O marcador interno só pode ser obtido pelo wrapper que persiste a reserva.
REVOKE EXECUTE ON FUNCTION public.iniciar_envio_notificacao(uuid,uuid,uuid)
 FROM PUBLIC,anon,authenticated,service_role,magika_integracao,magika_integracao_api,magika_simulador;

CREATE OR REPLACE FUNCTION public.marcar_notificacao_enviada(
 p_notificacao_id uuid,p_id_externo text,p_worker_id uuid DEFAULT NULL,p_lease_token uuid DEFAULT NULL)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE v_id_externo text:=nullif(btrim(p_id_externo),'');
BEGIN
 PERFORM magika_private.limite_worker_vinculado(p_worker_id,'notificacao');
 IF v_id_externo IS NULL THEN RAISE EXCEPTION 'Identificador externo do envio e obrigatorio.'; END IF;
 UPDATE public.notificacoes SET status='enviada',enviada_em=now(),id_externo=v_id_externo,
   ultimo_erro=NULL,worker_id=NULL,lease_token=NULL,lease_expires_at=NULL,updated_at=now()
 WHERE execucao_integracao_id IS NULL AND id=p_notificacao_id AND status='processando'
   AND worker_id=p_worker_id AND lease_token=p_lease_token
   AND envio_iniciado_em IS NOT NULL AND lease_expires_at>clock_timestamp();
 RETURN FOUND;
END $$;

CREATE FUNCTION magika_private.exigir_journal_confirmacao_notificacao()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
 IF NEW.execucao_integracao_id IS NOT NULL OR NEW.canal<>'whatsapp' OR NEW.status<>'enviada' THEN RETURN NEW; END IF;
 IF TG_OP='UPDATE' AND OLD.status='enviada' AND
    (NEW.id_externo,NEW.envio_iniciado_em,NEW.tentativas,NEW.enviada_em,NEW.canal,NEW.execucao_integracao_id)
    IS NOT DISTINCT FROM
    (OLD.id_externo,OLD.envio_iniciado_em,OLD.tentativas,OLD.enviada_em,OLD.canal,OLD.execucao_integracao_id)
 THEN RETURN NEW; END IF;
 IF TG_OP='UPDATE' AND OLD.status='processando' AND OLD.canal='whatsapp'
    AND OLD.execucao_integracao_id IS NULL AND OLD.lease_token IS NOT NULL AND OLD.lease_expires_at>clock_timestamp()
    AND NEW.envio_iniciado_em=OLD.envio_iniciado_em AND NEW.tentativas=OLD.tentativas
    AND EXISTS (
     SELECT 1 FROM magika_private.tentativas_notificacao t
     JOIN magika_private.evidencias_notificacao p ON p.tentativa_id=t.id AND p.origem='journal_worker' AND p.fase='preparada'
     JOIN magika_private.evidencias_notificacao r ON r.tentativa_id=t.id AND r.origem='journal_worker' AND r.fase='retorno_local'
     WHERE t.notificacao_id=OLD.id AND t.tentativa=OLD.tentativas AND t.marcador=OLD.envio_iniciado_em
      AND t.worker_id=OLD.worker_id AND t.referencia_transporte=NEW.id_externo
      AND t.usuario_id=auth.uid()
      AND p.autor_id=t.usuario_id AND r.autor_id=t.usuario_id
      AND p.referencia_transporte=t.referencia_transporte AND r.referencia_transporte=t.referencia_transporte
      AND p.observado_em<=r.observado_em
    ) THEN RETURN NEW; END IF;
 RAISE EXCEPTION 'Confirmacao exige reserva, lease ativo e journal correlacionado' USING ERRCODE='42501';
END $$;
REVOKE ALL ON FUNCTION magika_private.exigir_journal_confirmacao_notificacao()
 FROM PUBLIC,anon,authenticated,service_role,magika_integracao,magika_integracao_api,magika_simulador;
CREATE TRIGGER exigir_journal_confirmacao_notificacao BEFORE INSERT OR UPDATE ON public.notificacoes
 FOR EACH ROW WHEN (NEW.status='enviada')
 EXECUTE FUNCTION magika_private.exigir_journal_confirmacao_notificacao();
COMMIT;
