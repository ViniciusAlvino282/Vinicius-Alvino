BEGIN;
DO $m08$
DECLARE
 assinatura text;
 papel text;
 relacao text;
BEGIN
 IF NOT EXISTS (SELECT 1 FROM magika_private.marcos_operacao WHERE unico AND modo='legado') THEN
  RAISE EXCEPTION 'M08 deve iniciar no modo legado';
 END IF;
 IF NOT EXISTS (
   SELECT 1 FROM pg_proc WHERE oid='public.gerar_notificacoes_automaticas()'::regprocedure
    AND prosecdef AND pg_get_userbyid(proowner)='magika_executor_notificacoes'
    AND prosrc LIKE '%magika_private.marcos_gerar_proximidade()%'
    AND regexp_count(prosrc,'magika_private.renderizar_notificacao_futura')=3
    AND prosrc LIKE '%magika_private.antecedencia_notificacao_futura%'
 ) OR NOT has_function_privilege('magika_executor_notificacoes','magika_private.marcos_gerar_proximidade()','EXECUTE') THEN
  RAISE EXCEPTION 'Gerador M08 sem propriedade ou acesso do executor';
 END IF;
 FOREACH assinatura IN ARRAY ARRAY[
  'crm_marcos_notificacao_listar()', 'crm_marco_notificacao_salvar(uuid,bigint,text,integer,integer[],text,boolean)',
  'crm_marco_notificacao_excluir(uuid,bigint)', 'crm_marco_notificacao_historico(uuid)',
  'crm_marcos_horarios_consultar()', 'crm_marcos_horarios_salvar(bigint,time,boolean,time,time)',
  'crm_marco_notificacao_horario_salvar(uuid,bigint,time)', 'crm_marcos_notificacao_simular(date)',
  'crm_marcos_notificacao_operacao(date)'
 ] LOOP
  IF NOT has_function_privilege('authenticated','public.'||assinatura,'EXECUTE')
   OR has_function_privilege('anon','public.'||assinatura,'EXECUTE')
   OR has_function_privilege('service_role','public.'||assinatura,'EXECUTE')
   OR NOT (SELECT prosecdef AND array_to_string(proconfig,',') IN ('search_path=""','search_path=')
     FROM pg_proc WHERE oid=('public.'||assinatura)::regprocedure) THEN
   RAISE EXCEPTION 'RPC M08 com ACL ou search_path incompatível: %',assinatura;
  END IF;
 END LOOP;
 FOREACH relacao IN ARRAY ARRAY['marcos_notificacao','marcos_notificacao_historico','marcos_notificacao_horarios',
  'marcos_operacao','marcos_oportunidades','marcos_oportunidades_historico'] LOOP
  IF NOT (SELECT relrowsecurity FROM pg_class WHERE oid=('magika_private.'||relacao)::regclass) THEN
   RAISE EXCEPTION 'RLS ausente: %',relacao;
  END IF;
  FOREACH papel IN ARRAY ARRAY['anon','authenticated','service_role'] LOOP
   IF has_table_privilege(papel,'magika_private.'||relacao,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') THEN
    RAISE EXCEPTION 'Acesso direto indevido: % %',papel,relacao;
   END IF;
  END LOOP;
 END LOOP;
 FOREACH papel IN ARRAY ARRAY['anon','authenticated','service_role'] LOOP
  IF has_function_privilege(papel,'magika_private.marcos_mudar_modo(text)','EXECUTE')
   OR has_function_privilege(papel,'magika_private.marcos_gerar_proximidade()','EXECUTE') THEN
   RAISE EXCEPTION 'Controle ou gerador privado exposto: %',papel;
  END IF;
 END LOOP;
END $m08$;
COMMIT;
