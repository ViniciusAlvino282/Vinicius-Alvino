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
 WITH classificadas AS (
  SELECT o.id AS operacao_id,o.acao,o.tipo_concessao,o.status,o.tentativas,teto AS limite_tentativas,o.agendada_para,
    CASE o.status WHEN 'indeterminada' THEN 'indeterminadas' WHEN 'cancelada' THEN 'falhas_definitivas' ELSE 'operacoes' END AS lista
  FROM public.operacoes_grupo_whatsapp o
  WHERE (
    (teto IS NOT NULL AND o.status IN ('pendente','falha') AND o.tentativas>=teto AND o.worker_id IS NULL AND o.lease_token IS NULL)
    OR o.status='indeterminada'
    OR (o.status='cancelada' AND o.ultimo_erro IN ('validade_contratual_vencida','pagamento_ja_concedido_sem_acesso_vigente'))
  )
  -- No catálogo anterior à integração a coluna ainda não existe. Com a
  -- composição aplicada, apenas o escopo operacional pode aparecer no CRM.
  AND to_jsonb(o)->>'execucao_integracao_id' IS NULL
 ), ordenadas AS (
  SELECT c.*, row_number() OVER (PARTITION BY c.lista ORDER BY c.agendada_para,c.operacao_id) AS posicao
  FROM classificadas c
 ), listas AS (
  SELECT lista,jsonb_agg(to_jsonb(o)-'lista'-'posicao' ORDER BY posicao) AS registros
  FROM ordenadas o WHERE posicao<=p_limite GROUP BY lista
 )
 SELECT coalesce(jsonb_object_agg(lista,registros),'{}'::jsonb) INTO resultado FROM listas;
 RETURN jsonb_build_object('configuracao_disponivel',teto IS NOT NULL,'limite_tentativas',teto,
   'operacoes',coalesce(resultado->'operacoes','[]'::jsonb),
   'indeterminadas',coalesce(resultado->'indeterminadas','[]'::jsonb),
   'falhas_definitivas',coalesce(resultado->'falhas_definitivas','[]'::jsonb));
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
