BEGIN;
-- Executar depois de M08 e da transferência do gerador ao executor dedicado.
GRANT SELECT (execucao_integracao_id) ON public.periodos_acesso, public.participacoes_grupo TO magika_executor_notificacoes;
GRANT EXECUTE ON FUNCTION magika_private.marcos_gerar_proximidade() TO magika_executor_notificacoes;
REVOKE EXECUTE ON FUNCTION magika_private.marcos_gerar_proximidade() FROM service_role;
COMMIT;
