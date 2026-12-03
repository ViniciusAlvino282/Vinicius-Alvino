BEGIN;
DO $$ BEGIN IF current_database() !~ '^magika_concorrencia_[a-f0-9]{10}$' OR session_user <> 'postgres'
THEN RAISE EXCEPTION 'Somente laboratorio'; END IF; END $$;

CREATE INDEX notificacoes_whatsapp_indeterminadas_id ON public.notificacoes(id)
 WHERE status='resultado_indeterminado' AND canal='whatsapp' AND execucao_integracao_id IS NULL;

CREATE FUNCTION magika_private.classificar_journal_notificacao(p_tentativa_id uuid,p_reserva text)
RETURNS text LANGUAGE sql STABLE SET search_path='' AS $$
 SELECT CASE
  WHEN p_reserva IS NULL THEN 'legado'
  WHEN EXISTS (SELECT 1 FROM magika_private.auditoria_recuperacao_journal_notificacao r
    WHERE r.tentativa_id=p_tentativa_id AND r.resultado='conflito') THEN 'conflitante'
  WHEN (SELECT count(*) FROM magika_private.evidencias_notificacao e
    WHERE e.tentativa_id=p_tentativa_id AND e.origem='journal_worker'
    AND e.fase IN ('preparada','retorno_local'))=2 THEN 'journal_completo'
  ELSE 'insuficiente'
 END
$$;
REVOKE ALL ON FUNCTION magika_private.classificar_journal_notificacao(uuid,text)
 FROM PUBLIC,anon,authenticated,service_role,magika_integracao,magika_integracao_api,magika_simulador;

CREATE FUNCTION public.crm_listar_notificacoes_indeterminadas(
 p_classificacao text DEFAULT NULL,p_limite integer DEFAULT 50,p_apos uuid DEFAULT NULL)
RETURNS TABLE(notificacao_id uuid,tentativa_id uuid,tentativa integer,marcador timestamptz,classificacao text)
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
 PERFORM magika_private.autorizar_investigacao_notificacao(false);
 IF p_limite IS NULL OR p_limite NOT BETWEEN 1 AND 100
    OR p_classificacao NOT IN ('legado','conflitante','insuficiente','journal_completo') THEN
  RAISE EXCEPTION 'Parametros invalidos' USING ERRCODE='22023';
 END IF;
 RETURN QUERY
 SELECT n.id,a.id,a.tentativa,a.marcador,c.classificacao
 FROM public.notificacoes n
 LEFT JOIN LATERAL (
  SELECT t.id,t.tentativa,t.marcador,t.referencia_transporte FROM magika_private.tentativas_notificacao t
  WHERE t.notificacao_id=n.id ORDER BY t.tentativa DESC LIMIT 1
 ) a ON true
 CROSS JOIN LATERAL (SELECT magika_private.classificar_journal_notificacao(a.id,a.referencia_transporte) AS classificacao) c
 WHERE n.status='resultado_indeterminado' AND n.canal='whatsapp' AND n.execucao_integracao_id IS NULL
 AND (p_apos IS NULL OR n.id>p_apos) AND (p_classificacao IS NULL OR c.classificacao=p_classificacao)
 ORDER BY n.id LIMIT p_limite;
END $$;

-- Cada coleção possui seu próprio cursor UUID. Evidências exigem o ID da tentativa.
CREATE FUNCTION public.crm_paginar_historico_notificacao(
 p_notificacao_id uuid,p_colecao text,p_tentativa_id uuid DEFAULT NULL,p_limite integer DEFAULT 50,p_apos uuid DEFAULT NULL)
RETURNS TABLE(item_id uuid,dados jsonb) LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
 PERFORM magika_private.autorizar_investigacao_notificacao(false);
 IF p_notificacao_id IS NULL OR p_colecao IS NULL OR p_colecao NOT IN ('tentativas','evidencias','investigacoes','decisoes')
    OR p_limite IS NULL OR p_limite NOT BETWEEN 1 AND 100 OR (p_colecao='evidencias' AND p_tentativa_id IS NULL) THEN
  RAISE EXCEPTION 'Parametros invalidos' USING ERRCODE='22023';
 END IF;
 IF NOT EXISTS (SELECT 1 FROM public.notificacoes n
    WHERE n.id=p_notificacao_id AND n.canal='whatsapp' AND n.execucao_integracao_id IS NULL) THEN RETURN; END IF;
 CASE p_colecao
 WHEN 'tentativas' THEN
  RETURN QUERY SELECT a.id,to_jsonb(a)||jsonb_build_object('classificacao',
      magika_private.classificar_journal_notificacao(a.id,a.referencia_transporte))
   FROM magika_private.tentativas_notificacao a WHERE a.notificacao_id=p_notificacao_id
   AND (p_tentativa_id IS NULL OR a.id=p_tentativa_id) AND (p_apos IS NULL OR a.id>p_apos)
   ORDER BY a.id LIMIT p_limite;
 WHEN 'evidencias' THEN
  RETURN QUERY SELECT e.id,to_jsonb(e) FROM magika_private.evidencias_notificacao e
   JOIN magika_private.tentativas_notificacao a ON a.id=e.tentativa_id
   WHERE a.notificacao_id=p_notificacao_id AND a.id=p_tentativa_id AND (p_apos IS NULL OR e.id>p_apos)
   ORDER BY e.id LIMIT p_limite;
 WHEN 'investigacoes' THEN
  RETURN QUERY SELECT i.id,to_jsonb(i) FROM magika_private.investigacoes_notificacao i
   WHERE i.notificacao_id=p_notificacao_id AND (p_tentativa_id IS NULL OR i.tentativa_id=p_tentativa_id)
   AND (p_apos IS NULL OR i.id>p_apos) ORDER BY i.id LIMIT p_limite;
 WHEN 'decisoes' THEN
  RETURN QUERY SELECT i.id,to_jsonb(d) FROM magika_private.investigacoes_notificacao i
   JOIN magika_private.decisoes_notificacao d ON d.investigacao_id=i.id
   WHERE i.notificacao_id=p_notificacao_id AND (p_tentativa_id IS NULL OR i.tentativa_id=p_tentativa_id)
   AND (p_apos IS NULL OR i.id>p_apos) ORDER BY i.id LIMIT p_limite;
 END CASE;
END $$;

-- Resposta legada conserva as chaves, a ordem e o cursor da coleção de tentativas.
CREATE OR REPLACE FUNCTION public.crm_consultar_historico_notificacao(
 p_notificacao_id uuid,p_limite integer DEFAULT 50,p_apos uuid DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE n public.notificacoes%ROWTYPE; resultado jsonb;
BEGIN
 PERFORM magika_private.autorizar_investigacao_notificacao(false);
 IF p_notificacao_id IS NULL OR p_limite IS NULL OR p_limite NOT BETWEEN 1 AND 100 THEN
  RAISE EXCEPTION 'Parametros invalidos' USING ERRCODE='22023';
 END IF;
 SELECT * INTO n FROM public.notificacoes WHERE id=p_notificacao_id AND execucao_integracao_id IS NULL AND canal='whatsapp';
 IF NOT FOUND THEN RETURN NULL; END IF;
 SELECT coalesce(jsonb_agg(to_jsonb(t) ORDER BY t.id),'[]'::jsonb) INTO resultado FROM (
  SELECT a.*,
   (SELECT coalesce(jsonb_agg(to_jsonb(e) ORDER BY e.registrado_em,e.id),'[]'::jsonb) FROM (
    SELECT x.* FROM magika_private.evidencias_notificacao x WHERE x.tentativa_id=a.id
    ORDER BY x.registrado_em,x.id LIMIT 20
   ) e) AS evidencias
  FROM magika_private.tentativas_notificacao a WHERE a.notificacao_id=n.id AND (p_apos IS NULL OR a.id>p_apos)
  ORDER BY a.id LIMIT p_limite
 ) t;
 RETURN jsonb_build_object('notificacao_id',n.id,'status',n.status,'tentativas',resultado,
  'investigacoes',(SELECT coalesce(jsonb_agg(j.dados ORDER BY j.criado_em,j.id),'[]'::jsonb) FROM (
   SELECT i.id,i.criado_em,to_jsonb(i)||jsonb_build_object('decisao',to_jsonb(d)) AS dados
   FROM magika_private.investigacoes_notificacao i LEFT JOIN magika_private.decisoes_notificacao d ON d.investigacao_id=i.id
   WHERE i.notificacao_id=n.id ORDER BY i.criado_em,i.id LIMIT 50
  ) j),
  'legado_sem_tentativa',NOT EXISTS(SELECT 1 FROM magika_private.tentativas_notificacao a WHERE a.notificacao_id=n.id));
END $$;

REVOKE ALL ON FUNCTION public.crm_listar_notificacoes_indeterminadas(text,integer,uuid),
 public.crm_paginar_historico_notificacao(uuid,text,uuid,integer,uuid)
 FROM PUBLIC,anon,authenticated,service_role,magika_integracao,magika_integracao_api,magika_simulador;
GRANT EXECUTE ON FUNCTION public.crm_listar_notificacoes_indeterminadas(text,integer,uuid),
 public.crm_paginar_historico_notificacao(uuid,text,uuid,integer,uuid) TO authenticated;
COMMIT;
