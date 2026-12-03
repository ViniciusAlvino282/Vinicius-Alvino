BEGIN;
DO $$ BEGIN IF current_database() !~ '^magika_concorrencia_[a-f0-9]{10}$' OR session_user <> 'postgres'
THEN RAISE EXCEPTION 'Somente laboratorio'; END IF; END $$;

CREATE TABLE magika_private.tentativas_notificacao (
 id uuid PRIMARY KEY DEFAULT pg_catalog.gen_random_uuid(),
 notificacao_id uuid NOT NULL,
 tentativa integer NOT NULL CHECK(tentativa>0),
 usuario_id uuid NOT NULL,
 worker_id uuid NOT NULL,
 sessao_id uuid NOT NULL,
 transporte text NOT NULL CHECK(transporte='whatsapp'),
 marcador timestamptz NOT NULL,
 retorno_local text CHECK(retorno_local IN ('retorno_registrado','indeterminado')),
 identificador_externo text,
 UNIQUE(notificacao_id,tentativa)
);
ALTER TABLE magika_private.tentativas_notificacao ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON magika_private.tentativas_notificacao FROM PUBLIC,anon,authenticated,service_role,magika_integracao;

CREATE FUNCTION magika_private.registrar_tentativa_notificacao()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
 IF NEW.execucao_integracao_id IS NOT NULL THEN RETURN NEW; END IF;
 IF OLD.envio_iniciado_em IS NULL AND NEW.envio_iniciado_em IS NOT NULL
   AND OLD.status='processando' AND NEW.status='processando' THEN
  INSERT INTO magika_private.tentativas_notificacao(notificacao_id,tentativa,usuario_id,worker_id,sessao_id,transporte,marcador)
  SELECT NEW.id,NEW.tentativas,v.usuario_id,v.worker_id,v.sessao_id,'whatsapp',NEW.envio_iniciado_em
  FROM magika_private.vinculos_workers_operacionais v
  WHERE v.worker_id=NEW.worker_id AND v.usuario_id=auth.uid() AND v.finalidade='notificacao'
    AND v.revogado_em IS NULL AND v.valido_ate>pg_catalog.clock_timestamp();
  IF NOT FOUND THEN RAISE EXCEPTION 'Tentativa sem vinculo operacional' USING ERRCODE='42501'; END IF;
 ELSIF OLD.status='processando' AND NEW.status IN ('enviada','resultado_indeterminado') THEN
  UPDATE magika_private.tentativas_notificacao t
  SET retorno_local=CASE NEW.status WHEN 'enviada' THEN 'retorno_registrado' ELSE 'indeterminado' END,
      identificador_externo=CASE WHEN NEW.status='enviada' THEN NEW.id_externo END
  WHERE t.notificacao_id=OLD.id AND t.tentativa=OLD.tentativas AND t.marcador=OLD.envio_iniciado_em
    AND t.worker_id=OLD.worker_id AND t.retorno_local IS NULL;
 END IF;
 RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION magika_private.registrar_tentativa_notificacao() FROM PUBLIC,anon,authenticated,service_role,magika_integracao;
CREATE TRIGGER registrar_tentativa_notificacao
AFTER UPDATE OF envio_iniciado_em,status ON public.notificacoes
FOR EACH ROW EXECUTE FUNCTION magika_private.registrar_tentativa_notificacao();
COMMIT;
