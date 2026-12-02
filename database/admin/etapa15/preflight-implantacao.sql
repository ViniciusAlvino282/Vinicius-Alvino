-- Somente leitura. Executar pelo cliente conectado ao projeto previamente verificado.
BEGIN TRANSACTION READ ONLY;
SELECT current_database() banco,current_user papel,session_user sessao,current_setting('server_version_num') versao;
SELECT rolname,rolsuper,rolcreatedb,rolcreaterole,rolbypassrls,rolreplication,rolinherit,rolcanlogin FROM pg_roles WHERE rolname IN ('postgres','magika_executor_notificacoes') ORDER BY 1;
SELECT n.nspname,c.relname,c.relkind,pg_get_userbyid(c.relowner) proprietario,c.relrowsecurity,c.relforcerowsecurity,c.relacl::text acl
FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname IN ('public','magika_private') AND c.relkind IN ('r','v','p') ORDER BY 1,2;
SELECT n.nspname,p.proname,pg_get_function_identity_arguments(p.oid) args,pg_get_userbyid(p.proowner) proprietario,p.prosecdef,p.proacl::text acl
FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname IN ('public','magika_private') ORDER BY 1,2,3;
SELECT pg_get_userbyid(roleid) papel,pg_get_userbyid(member) membro,pg_get_userbyid(grantor) origem,admin_option,inherit_option,set_option FROM pg_auth_members WHERE pg_get_userbyid(member) IN ('postgres','anon','authenticated','service_role','authenticator','magika_executor_notificacoes') ORDER BY 1,2,3;
SELECT schemaname,tablename,policyname,roles,cmd,qual,with_check FROM pg_policies WHERE schemaname IN ('public','magika_private') ORDER BY 1,2,3;
SELECT to_regclass('supabase_migrations.schema_migrations') IS NOT NULL AS historico_disponivel;
ROLLBACK;
