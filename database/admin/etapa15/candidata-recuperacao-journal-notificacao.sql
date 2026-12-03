BEGIN;
DO $$ BEGIN IF current_database() !~ '^magika_concorrencia_[a-f0-9]{10}$' OR session_user <> 'postgres'
THEN RAISE EXCEPTION 'Somente laboratorio'; END IF; END $$;

CREATE EXTENSION IF NOT EXISTS pgcrypto WITH SCHEMA magika_private;
DO $ddl$
DECLARE esquema text;
BEGIN
 SELECT n.nspname INTO STRICT esquema FROM pg_catalog.pg_extension e
 JOIN pg_catalog.pg_namespace n ON n.oid=e.extnamespace WHERE e.extname='pgcrypto';
 EXECUTE format($func$
  CREATE FUNCTION magika_private.validar_hmac_journal_notificacao(p_conteudo text,p_assinatura bytea,p_chave bytea)
  RETURNS boolean LANGUAGE sql IMMUTABLE STRICT SET search_path='' AS $corpo$
   SELECT %1$I.hmac(%1$I.hmac(convert_to(E'magika:notificacao:v1\n'||p_conteudo,'UTF8'),p_chave,'sha256'),p_chave,'sha256')
        = %1$I.hmac(p_assinatura,p_chave,'sha256')
  $corpo$
 $func$,esquema);
END $ddl$;

-- Provisionamento administrativo fora da API, inclusive para chaves históricas.
CREATE TABLE magika_private.chaves_recuperacao_journal_notificacao (
 worker_id uuid NOT NULL,
 chave bytea NOT NULL CHECK(octet_length(chave)=32),
 PRIMARY KEY(worker_id,chave)
);
ALTER TABLE magika_private.chaves_recuperacao_journal_notificacao ENABLE ROW LEVEL SECURITY;

CREATE TABLE magika_private.auditoria_recuperacao_journal_notificacao (
 tentativa_id uuid NOT NULL REFERENCES magika_private.tentativas_notificacao(id) ON DELETE RESTRICT,
 fase text NOT NULL CHECK(fase IN ('preparada','retorno_local')),
 digest text NOT NULL CHECK(digest ~ '^[a-f0-9]{64}$'),
 resultado text NOT NULL CHECK(resultado IN ('registrada','ja_registrada','conflito','fora_de_ordem')),
 administrador_id uuid NOT NULL,
 registrado_em timestamptz NOT NULL DEFAULT clock_timestamp(),
 PRIMARY KEY(tentativa_id,fase,digest,resultado)
);
ALTER TABLE magika_private.auditoria_recuperacao_journal_notificacao ENABLE ROW LEVEL SECURITY;
CREATE TRIGGER auditoria_recuperacao_journal_imutavel BEFORE UPDATE OR DELETE
 ON magika_private.auditoria_recuperacao_journal_notificacao
 FOR EACH ROW EXECUTE FUNCTION magika_private.bloquear_edicao_historico_notificacao();
REVOKE ALL ON magika_private.chaves_recuperacao_journal_notificacao,magika_private.auditoria_recuperacao_journal_notificacao
 FROM PUBLIC,anon,authenticated,service_role,magika_integracao,magika_integracao_api,magika_simulador;
REVOKE ALL ON FUNCTION magika_private.validar_hmac_journal_notificacao(text,bytea,bytea)
 FROM PUBLIC,anon,authenticated,service_role,magika_integracao,magika_integracao_api,magika_simulador;

CREATE FUNCTION public.crm_recuperar_evidencia_journal_notificacao(p_tentativa_id uuid,p_conteudo text,p_assinatura text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE
 t magika_private.tentativas_notificacao%ROWTYPE;
 e magika_private.evidencias_notificacao%ROWTYPE;
 registro jsonb;
 v_fase text;
 digest text;
 observado timestamptz;
 resultado text;
 evidencia_id uuid;
BEGIN
 PERFORM magika_private.autorizar_investigacao_notificacao(true);
 PERFORM 1 FROM auth.sessions s WHERE s.user_id=auth.uid()
  AND s.id::text=(nullif(current_setting('request.jwt.claims',true),'')::jsonb->>'session_id')
  AND (s.not_after IS NULL OR s.not_after>clock_timestamp()) FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Sessao administrativa inativa' USING ERRCODE='42501'; END IF;
 IF p_tentativa_id IS NULL OR p_conteudo IS NULL OR octet_length(p_conteudo) NOT BETWEEN 1 AND 4096
    OR p_assinatura IS NULL OR p_assinatura !~ '^[a-f0-9]{64}$' THEN
  RAISE EXCEPTION 'Envelope invalido' USING ERRCODE='22023';
 END IF;
 -- A mesma linha serializa ingestão, registro ativo, investigação e decisão.
 SELECT a.* INTO t FROM magika_private.tentativas_notificacao a
 JOIN public.notificacoes n ON n.id=a.notificacao_id
 WHERE a.id=p_tentativa_id AND n.execucao_integracao_id IS NULL AND n.canal='whatsapp'
 FOR UPDATE OF n;
 IF NOT FOUND THEN RETURN jsonb_build_object('resultado','tentativa_indisponivel'); END IF;
 IF t.referencia_transporte IS NULL THEN RETURN jsonb_build_object('resultado','legado_sem_reserva'); END IF;
 IF NOT EXISTS (SELECT 1 FROM magika_private.chaves_recuperacao_journal_notificacao c
   WHERE c.worker_id=t.worker_id AND magika_private.validar_hmac_journal_notificacao(
       p_conteudo,decode(p_assinatura,'hex'),c.chave)) THEN
  RAISE EXCEPTION 'Envelope sem assinatura valida' USING ERRCODE='22023';
 END IF;
 registro:=p_conteudo::jsonb;
 v_fase:=registro->>'fase';
 IF registro->'versao' IS DISTINCT FROM '1'::jsonb OR v_fase IS NULL OR v_fase NOT IN ('preparada','retorno_local')
    OR coalesce(registro->>'observadoEm','') !~ '^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d{3}Z$' THEN
  RAISE EXCEPTION 'Registro invalido' USING ERRCODE='22023';
 END IF;
 observado:=(registro->>'observadoEm')::timestamptz;
 digest:=encode(sha256(convert_to(p_conteudo,'UTF8')),'hex');

 IF (registro->>'ambiente',registro->'execucaoId',registro->>'tentativaId',registro->>'notificacaoId',
     registro->>'workerId',registro->>'sessaoId',registro->>'messageId') IS DISTINCT FROM
    ('PRODUCAO'::text,'null'::jsonb,t.id::text,t.notificacao_id::text,t.worker_id::text,t.sessao_id::text,t.referencia_transporte) THEN
  resultado:='conflito';
 ELSE
  SELECT * INTO e FROM magika_private.evidencias_notificacao x
   WHERE x.tentativa_id=t.id AND x.origem='journal_worker' AND x.fase=v_fase;
  IF FOUND THEN
   IF (e.digest,e.observado_em,e.autor_id,e.referencia_transporte) IS DISTINCT FROM
      (digest,observado,t.usuario_id,t.referencia_transporte) THEN
    resultado:='conflito';
   ELSE
    resultado:='ja_registrada';
    evidencia_id:=e.id;
   END IF;
  ELSIF v_fase='retorno_local' AND NOT EXISTS (
   SELECT 1 FROM magika_private.evidencias_notificacao x WHERE x.tentativa_id=t.id
   AND x.origem='journal_worker' AND x.fase='preparada' AND x.observado_em<=observado
  ) THEN
   resultado:='fora_de_ordem';
  ELSE
   INSERT INTO magika_private.evidencias_notificacao
    (tentativa_id,autor_id,origem,fase,referencia_transporte,digest,observado_em)
    VALUES(t.id,t.usuario_id,'journal_worker',v_fase,t.referencia_transporte,digest,observado)
    RETURNING id INTO evidencia_id;
   resultado:='registrada';
  END IF;
 END IF;

 INSERT INTO magika_private.auditoria_recuperacao_journal_notificacao
  (tentativa_id,fase,digest,resultado,administrador_id)
  VALUES(t.id,v_fase,digest,resultado,auth.uid()) ON CONFLICT DO NOTHING;
 RETURN jsonb_build_object('resultado',resultado,'evidencia_id',evidencia_id);
END $$;
REVOKE ALL ON FUNCTION public.crm_recuperar_evidencia_journal_notificacao(uuid,text,text)
 FROM PUBLIC,anon,authenticated,service_role,magika_integracao,magika_integracao_api,magika_simulador;
GRANT EXECUTE ON FUNCTION public.crm_recuperar_evidencia_journal_notificacao(uuid,text,text) TO authenticated;
COMMIT;
