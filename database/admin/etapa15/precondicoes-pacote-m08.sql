BEGIN;
DO $identidade_m08$
BEGIN
 IF current_database() <> 'postgres' OR current_user <> 'postgres' OR session_user <> 'postgres'
  OR current_setting('server_version_num')::int NOT BETWEEN 170000 AND 179999
  OR NOT EXISTS(SELECT 1 FROM pg_roles WHERE rolname=current_user AND NOT rolsuper
     AND rolcreaterole AND rolcreatedb AND rolbypassrls) THEN
  RAISE EXCEPTION 'Identidade administrativa ou versão divergente';
 END IF;
 IF to_regnamespace('integracao_privada') IS NOT NULL
  OR to_regclass('magika_private.marcos_notificacao') IS NOT NULL
  OR to_regrole('magika_executor_notificacoes') IS NOT NULL THEN
  RAISE EXCEPTION 'O pacote integral exige a base anterior a H1 e M08';
 END IF;
 IF (SELECT md5(replace(prosrc,chr(13),'')) FROM pg_proc
     WHERE oid='public.gerar_notificacoes_automaticas()'::regprocedure)
    IS DISTINCT FROM '0f8f2c8461ca5223d3c13ff96fd72943' THEN
  RAISE EXCEPTION 'Gerador do catálogo base divergente';
 END IF;
END $identidade_m08$;
COMMIT;
