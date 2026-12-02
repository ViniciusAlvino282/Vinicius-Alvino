-- Candidato isolado: consulta operacional somente leitura, sem reprocessar.
BEGIN;
DO $$ BEGIN IF current_database() !~ '^magika_concorrencia_[a-f0-9]{10}(_integral)?$' THEN RAISE EXCEPTION 'Candidato exclusivo do laboratorio'; END IF; END $$;
CREATE FUNCTION magika_private.crm_listar_tentativas_esgotadas(p_limite integer DEFAULT 100)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE teto integer; resultado jsonb;
BEGIN
 IF auth.uid() IS NULL OR coalesce(magika_private.perfil(),'') NOT IN ('administrador','operador') THEN
  RAISE EXCEPTION 'Acesso negado' USING ERRCODE='42501';
 END IF;
 IF p_limite IS NULL OR p_limite NOT BETWEEN 1 AND 100 THEN
  RAISE EXCEPTION 'Limite de consulta invalido' USING ERRCODE='22023';
 END IF;
 SELECT c.limite_tentativas INTO teto FROM public.bots b
 JOIN public.configuracoes_bot c ON c.bot_id=b.id
 WHERE b.ativo AND b.habilitado_operacao;
 SELECT coalesce(jsonb_agg(to_jsonb(q) ORDER BY q.agendada_para,q.operacao_id),'[]'::jsonb) INTO resultado
 FROM (
  SELECT o.id AS operacao_id,o.acao,o.tipo_concessao,o.status,o.tentativas,teto AS limite_tentativas,o.agendada_para
  FROM public.operacoes_grupo_whatsapp o
  WHERE teto IS NOT NULL AND o.status IN ('pendente','falha') AND o.tentativas>=teto
  AND o.worker_id IS NULL AND o.lease_token IS NULL
  ORDER BY o.agendada_para,o.id LIMIT p_limite
 ) q;
 RETURN jsonb_build_object('configuracao_disponivel',teto IS NOT NULL,'limite_tentativas',teto,'operacoes',resultado);
END $$;
REVOKE ALL ON FUNCTION magika_private.crm_listar_tentativas_esgotadas(integer) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION magika_private.crm_listar_tentativas_esgotadas(integer) TO authenticated;
CREATE FUNCTION public.crm_listar_tentativas_esgotadas(p_limite integer DEFAULT 100)
RETURNS jsonb LANGUAGE sql SET search_path='' AS $$
 SELECT magika_private.crm_listar_tentativas_esgotadas(p_limite)
$$;
REVOKE ALL ON FUNCTION public.crm_listar_tentativas_esgotadas(integer) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.crm_listar_tentativas_esgotadas(integer) TO authenticated;
COMMIT;
