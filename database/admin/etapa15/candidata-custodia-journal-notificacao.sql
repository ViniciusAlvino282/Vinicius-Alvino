BEGIN;
DO $$ BEGIN IF current_database() !~ '^magika_concorrencia_[a-f0-9]{10}$' OR session_user <> 'postgres'
THEN RAISE EXCEPTION 'Somente laboratorio'; END IF; END $$;

CREATE ROLE magika_custodio_journal NOLOGIN NOINHERIT NOSUPERUSER NOBYPASSRLS NOCREATEROLE NOCREATEDB;
CREATE SCHEMA magika_custodia;
REVOKE ALL ON SCHEMA magika_custodia FROM PUBLIC;
GRANT USAGE ON SCHEMA magika_custodia TO magika_custodio_journal;

LOCK TABLE magika_private.chaves_recuperacao_journal_notificacao IN ACCESS EXCLUSIVE MODE;
DO $$ BEGIN
 IF EXISTS (SELECT 1 FROM magika_private.chaves_recuperacao_journal_notificacao) THEN
  RAISE EXCEPTION 'Inventarie a vigencia das chaves antes de migrar a custodia';
 END IF;
END $$;
ALTER TABLE magika_private.chaves_recuperacao_journal_notificacao
 DROP CONSTRAINT chaves_recuperacao_journal_notificacao_pkey,
 ADD COLUMN vigente_desde timestamptz NOT NULL CHECK(isfinite(vigente_desde)),
 ADD COLUMN vigente_ate timestamptz CHECK(vigente_ate>vigente_desde AND isfinite(vigente_ate)),
 ADD COLUMN impressao bytea GENERATED ALWAYS AS (sha256(chave)) STORED UNIQUE,
 ADD PRIMARY KEY(worker_id,vigente_desde),
 ALTER COLUMN chave SET STATISTICS 0,
 ALTER COLUMN impressao SET STATISTICS 0;
REVOKE ALL ON magika_private.chaves_recuperacao_journal_notificacao FROM authenticator,supabase_auth_admin,magika_custodio_journal;

-- Entrada exclusiva do custodiante via conexão SQL parametrizada. A API CRM
-- continua sem leitura, escrita ou provisionamento e recebe somente a evidência.
CREATE FUNCTION magika_custodia.provisionar_chave_journal(p_worker_id uuid,p_chave bytea,p_vigente_desde timestamptz)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE anterior magika_private.chaves_recuperacao_journal_notificacao%ROWTYPE;
BEGIN
 IF p_worker_id IS NULL OR p_chave IS NULL OR octet_length(p_chave)<>32
    OR p_vigente_desde IS NULL OR NOT isfinite(p_vigente_desde) THEN
  RAISE EXCEPTION 'Parametros de custodia invalidos' USING ERRCODE='22023';
 END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended('magika:journal:'||p_worker_id::text,0));
 SELECT * INTO anterior FROM magika_private.chaves_recuperacao_journal_notificacao
  WHERE worker_id=p_worker_id ORDER BY vigente_desde DESC LIMIT 1;
 IF FOUND THEN
  IF anterior.vigente_desde=p_vigente_desde AND anterior.impressao=sha256(p_chave) THEN RETURN; END IF;
  IF p_vigente_desde<=anterior.vigente_desde OR p_vigente_desde<clock_timestamp() THEN
   RAISE EXCEPTION 'Rotacao exige vigencia posterior e programada' USING ERRCODE='22023';
  END IF;
  UPDATE magika_private.chaves_recuperacao_journal_notificacao
   SET vigente_ate=p_vigente_desde WHERE worker_id=p_worker_id AND vigente_desde=anterior.vigente_desde;
 END IF;
 INSERT INTO magika_private.chaves_recuperacao_journal_notificacao(worker_id,chave,vigente_desde)
  VALUES(p_worker_id,p_chave,p_vigente_desde);
EXCEPTION WHEN unique_violation THEN
 RAISE EXCEPTION 'Chave ja provisionada' USING ERRCODE='22023';
END $$;
REVOKE ALL ON FUNCTION magika_custodia.provisionar_chave_journal(uuid,bytea,timestamptz) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION magika_custodia.provisionar_chave_journal(uuid,bytea,timestamptz) TO magika_custodio_journal;

-- Vincula a seleção à data gravada na tentativa, nunca à data alegada no envelope.
DO $alter$
DECLARE
 ddl text:=pg_get_functiondef('public.crm_recuperar_evidencia_journal_notificacao(uuid,text,text)'::regprocedure);
 ancora constant text:='WHERE c.worker_id=t.worker_id AND magika_private.validar_hmac_journal_notificacao(';
BEGIN
 IF cardinality(string_to_array(ddl,ancora))<>2 THEN RAISE EXCEPTION 'Referencia de ingestao divergente'; END IF;
 EXECUTE replace(ddl,ancora,
  'WHERE c.worker_id=t.worker_id AND c.vigente_desde<=t.marcador AND (c.vigente_ate IS NULL OR c.vigente_ate>t.marcador)
   AND magika_private.validar_hmac_journal_notificacao(');
END $alter$;
COMMIT;
