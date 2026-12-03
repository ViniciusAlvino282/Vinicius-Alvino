BEGIN;
DO $$ BEGIN IF current_database() !~ '^magika_concorrencia_[a-f0-9]{10}$' OR session_user <> 'postgres'
THEN RAISE EXCEPTION 'Somente laboratorio'; END IF; END $$;

CREATE TABLE magika_private.evidencias_notificacao (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 tentativa_id uuid NOT NULL REFERENCES magika_private.tentativas_notificacao(id) ON DELETE RESTRICT,
 autor_id uuid NOT NULL,
 origem text NOT NULL CHECK(origem IN ('journal_worker','registro_administrativo')),
 fase text NOT NULL CHECK(fase IN ('preparada','retorno_local','observacao')),
 referencia_transporte text NOT NULL CHECK(referencia_transporte ~ '^[A-F0-9]{32}$'),
 digest text NOT NULL CHECK(digest ~ '^[a-f0-9]{64}$'),
 observado_em timestamptz NOT NULL CHECK(isfinite(observado_em)),
 registrado_em timestamptz NOT NULL DEFAULT clock_timestamp(),
 classificacao text NOT NULL DEFAULT 'nao_conclusiva' CHECK(classificacao='nao_conclusiva'),
 UNIQUE(tentativa_id,origem,fase,digest)
);
CREATE INDEX evidencias_notificacao_tentativa_data ON magika_private.evidencias_notificacao(tentativa_id,registrado_em,id);
CREATE TABLE magika_private.investigacoes_notificacao (
 id uuid PRIMARY KEY,
 notificacao_id uuid NOT NULL,
 tentativa_id uuid REFERENCES magika_private.tentativas_notificacao(id) ON DELETE RESTRICT,
 solicitante_id uuid NOT NULL,
 justificativa text NOT NULL CHECK(char_length(justificativa) BETWEEN 10 AND 500),
 criado_em timestamptz NOT NULL DEFAULT clock_timestamp()
);
CREATE INDEX investigacoes_notificacao_operacao ON magika_private.investigacoes_notificacao(notificacao_id,criado_em,id);
CREATE TABLE magika_private.decisoes_notificacao (
 investigacao_id uuid PRIMARY KEY REFERENCES magika_private.investigacoes_notificacao(id) ON DELETE RESTRICT,
 administrador_id uuid NOT NULL,
 resultado text NOT NULL CHECK(resultado='inconclusivo'),
 justificativa text NOT NULL CHECK(char_length(justificativa) BETWEEN 10 AND 500),
 evidencias uuid[] NOT NULL,
 criado_em timestamptz NOT NULL DEFAULT clock_timestamp()
);
ALTER TABLE magika_private.evidencias_notificacao ENABLE ROW LEVEL SECURITY;
ALTER TABLE magika_private.investigacoes_notificacao ENABLE ROW LEVEL SECURITY;
ALTER TABLE magika_private.decisoes_notificacao ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON magika_private.evidencias_notificacao,magika_private.investigacoes_notificacao,magika_private.decisoes_notificacao FROM PUBLIC,anon,authenticated,service_role,magika_integracao,magika_integracao_api,magika_simulador;
CREATE FUNCTION magika_private.bloquear_edicao_historico_notificacao()
RETURNS trigger LANGUAGE plpgsql SET search_path='' AS $$
BEGIN RAISE EXCEPTION 'Historico imutavel' USING ERRCODE='42501'; END $$;
REVOKE ALL ON FUNCTION magika_private.bloquear_edicao_historico_notificacao() FROM PUBLIC,anon,authenticated,service_role,magika_integracao,magika_integracao_api,magika_simulador;
CREATE TRIGGER evidencia_imutavel BEFORE UPDATE OR DELETE ON magika_private.evidencias_notificacao FOR EACH ROW EXECUTE FUNCTION magika_private.bloquear_edicao_historico_notificacao();
CREATE TRIGGER investigacao_imutavel BEFORE UPDATE OR DELETE ON magika_private.investigacoes_notificacao FOR EACH ROW EXECUTE FUNCTION magika_private.bloquear_edicao_historico_notificacao();
CREATE TRIGGER decisao_imutavel BEFORE UPDATE OR DELETE ON magika_private.decisoes_notificacao FOR EACH ROW EXECUTE FUNCTION magika_private.bloquear_edicao_historico_notificacao();

CREATE FUNCTION magika_private.autorizar_investigacao_notificacao(p_admin boolean)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
 IF auth.uid() IS NULL OR coalesce(magika_private.perfil(),'') NOT IN ('administrador','operador') THEN
 RAISE EXCEPTION 'Acesso negado' USING ERRCODE='42501'; END IF;
 PERFORM 1 FROM magika_private.usuarios_perfis WHERE usuario_id=auth.uid() AND ativo
 AND (perfil='administrador' OR (NOT p_admin AND perfil='operador')) FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Acesso negado' USING ERRCODE='42501'; END IF;
END $$;
REVOKE ALL ON FUNCTION magika_private.autorizar_investigacao_notificacao(boolean) FROM PUBLIC,anon,authenticated,service_role,magika_integracao,magika_integracao_api,magika_simulador;

CREATE FUNCTION public.crm_consultar_historico_notificacao(p_notificacao_id uuid,p_limite integer DEFAULT 50,p_apos uuid DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE n public.notificacoes%ROWTYPE; resultado jsonb;
BEGIN
 PERFORM magika_private.autorizar_investigacao_notificacao(false);
 IF p_notificacao_id IS NULL OR p_limite IS NULL OR p_limite NOT BETWEEN 1 AND 100 THEN RAISE EXCEPTION 'Parametros invalidos' USING ERRCODE='22023'; END IF;
 SELECT * INTO n FROM public.notificacoes WHERE id=p_notificacao_id AND execucao_integracao_id IS NULL AND canal='whatsapp';
 IF NOT FOUND THEN RETURN NULL; END IF;
 SELECT coalesce(jsonb_agg(to_jsonb(t) ORDER BY t.id),'[]'::jsonb) INTO resultado FROM
 (SELECT a.id,a.tentativa,a.worker_id,a.sessao_id,a.marcador,a.referencia_transporte,a.retorno_local,
  (SELECT coalesce(jsonb_agg(to_jsonb(e) ORDER BY e.registrado_em,e.id),'[]'::jsonb) FROM magika_private.evidencias_notificacao e WHERE e.tentativa_id=a.id) AS evidencias
  FROM magika_private.tentativas_notificacao a WHERE a.notificacao_id=n.id AND (p_apos IS NULL OR a.id>p_apos)
  ORDER BY a.id LIMIT p_limite) t;
 RETURN jsonb_build_object('notificacao_id',n.id,'status',n.status,'tentativas',resultado,
 'investigacoes',(SELECT coalesce(jsonb_agg(to_jsonb(i) || jsonb_build_object('decisao',to_jsonb(d)) ORDER BY i.criado_em,i.id),'[]'::jsonb)
 FROM magika_private.investigacoes_notificacao i LEFT JOIN magika_private.decisoes_notificacao d ON d.investigacao_id=i.id WHERE i.notificacao_id=n.id),
 'legado_sem_tentativa',NOT EXISTS(SELECT 1 FROM magika_private.tentativas_notificacao a WHERE a.notificacao_id=n.id));
END $$;

CREATE FUNCTION public.crm_solicitar_investigacao_notificacao(p_id uuid,p_notificacao_id uuid,p_tentativa_id uuid,p_justificativa text)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE anterior magika_private.investigacoes_notificacao%ROWTYPE;
BEGIN
 PERFORM magika_private.autorizar_investigacao_notificacao(false);
 IF p_id IS NULL OR p_justificativa IS NULL OR char_length(btrim(p_justificativa)) NOT BETWEEN 10 AND 500 THEN RAISE EXCEPTION 'Parametros invalidos' USING ERRCODE='22023'; END IF;
 PERFORM 1 FROM public.notificacoes WHERE id=p_notificacao_id AND execucao_integracao_id IS NULL AND canal='whatsapp' AND status='resultado_indeterminado' FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Notificacao fora da quarentena' USING ERRCODE='22023'; END IF;
 IF p_tentativa_id IS NOT NULL AND NOT EXISTS(SELECT 1 FROM magika_private.tentativas_notificacao WHERE id=p_tentativa_id AND notificacao_id=p_notificacao_id) THEN RAISE EXCEPTION 'Tentativa divergente' USING ERRCODE='22023'; END IF;
 INSERT INTO magika_private.investigacoes_notificacao(id,notificacao_id,tentativa_id,solicitante_id,justificativa)
 VALUES(p_id,p_notificacao_id,p_tentativa_id,auth.uid(),btrim(p_justificativa)) ON CONFLICT(id) DO NOTHING;
 SELECT * INTO anterior FROM magika_private.investigacoes_notificacao WHERE id=p_id;
 IF (anterior.notificacao_id,anterior.tentativa_id,anterior.solicitante_id,anterior.justificativa) IS DISTINCT FROM
 (p_notificacao_id,p_tentativa_id,auth.uid(),btrim(p_justificativa)) THEN RAISE EXCEPTION 'Solicitacao divergente' USING ERRCODE='22023'; END IF;
 RETURN p_id;
END $$;

CREATE FUNCTION public.crm_decidir_investigacao_notificacao(p_investigacao_id uuid,p_resultado text,p_justificativa text,p_evidencias uuid[] DEFAULT ARRAY[]::uuid[])
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE i magika_private.investigacoes_notificacao%ROWTYPE; d magika_private.decisoes_notificacao%ROWTYPE; ids uuid[];
BEGIN
 PERFORM magika_private.autorizar_investigacao_notificacao(true);
 IF p_resultado IS DISTINCT FROM 'inconclusivo' OR p_justificativa IS NULL OR char_length(btrim(p_justificativa)) NOT BETWEEN 10 AND 500 OR p_evidencias IS NULL OR cardinality(p_evidencias)>100 OR array_position(p_evidencias,NULL::uuid) IS NOT NULL THEN
 RAISE EXCEPTION 'Decisao indisponivel ou parametros invalidos' USING ERRCODE='22023'; END IF;
 SELECT * INTO i FROM magika_private.investigacoes_notificacao WHERE id=p_investigacao_id;
 IF NOT FOUND THEN RAISE EXCEPTION 'Investigacao inexistente' USING ERRCODE='22023'; END IF;
 PERFORM 1 FROM public.notificacoes WHERE id=i.notificacao_id AND execucao_integracao_id IS NULL AND status='resultado_indeterminado' FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Notificacao fora da quarentena' USING ERRCODE='22023'; END IF;
 SELECT coalesce(array_agg(DISTINCT x ORDER BY x),ARRAY[]::uuid[]) INTO ids FROM unnest(p_evidencias) x;
 IF EXISTS(SELECT 1 FROM unnest(ids) x WHERE NOT EXISTS(SELECT 1 FROM magika_private.evidencias_notificacao e WHERE e.id=x AND e.tentativa_id=i.tentativa_id)) THEN RAISE EXCEPTION 'Evidencia divergente' USING ERRCODE='22023'; END IF;
 INSERT INTO magika_private.decisoes_notificacao(investigacao_id,administrador_id,resultado,justificativa,evidencias)
 VALUES(i.id,auth.uid(),p_resultado,btrim(p_justificativa),ids) ON CONFLICT(investigacao_id) DO NOTHING;
 SELECT * INTO d FROM magika_private.decisoes_notificacao WHERE investigacao_id=i.id;
 IF (d.administrador_id,d.resultado,d.justificativa,d.evidencias) IS DISTINCT FROM (auth.uid(),p_resultado,btrim(p_justificativa),ids) THEN RAISE EXCEPTION 'Decisao divergente' USING ERRCODE='22023'; END IF;
 RETURN i.id;
END $$;

REVOKE ALL ON FUNCTION public.crm_consultar_historico_notificacao(uuid,integer,uuid),public.crm_solicitar_investigacao_notificacao(uuid,uuid,uuid,text),public.crm_decidir_investigacao_notificacao(uuid,text,text,uuid[]) FROM PUBLIC,anon,authenticated,service_role,magika_integracao,magika_integracao_api,magika_simulador;
GRANT EXECUTE ON FUNCTION public.crm_consultar_historico_notificacao(uuid,integer,uuid),public.crm_solicitar_investigacao_notificacao(uuid,uuid,uuid,text),public.crm_decidir_investigacao_notificacao(uuid,text,text,uuid[]) TO authenticated;
COMMIT;
