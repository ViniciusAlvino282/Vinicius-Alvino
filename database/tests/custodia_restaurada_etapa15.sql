-- Executar somente no clone descartavel restaurado. Nao criar novas chaves.
BEGIN;
DO $teste$
DECLARE
 t record; a uuid; s uuid; operador uuid:=gen_random_uuid(); sessao_operador uuid:=gen_random_uuid();
 conteudo text; assinatura text; assinatura_errada text; esquema text;
 papel text; r jsonb; n integer:=0; vigencias integer:=0;
BEGIN
 ASSERT current_database() ~ '^magika_concorrencia_[a-f0-9]{10}_hist_[a-f0-9]{8}$';
 ASSERT session_user='postgres';
 SELECT ns.nspname INTO STRICT esquema FROM pg_extension ex JOIN pg_namespace ns ON ns.oid=ex.extnamespace WHERE ex.extname='pgcrypto';
 FOREACH papel IN ARRAY ARRAY['anon','authenticated','service_role','authenticator','supabase_auth_admin','magika_integracao','magika_integracao_api','magika_simulador','magika_custodio_journal'] LOOP
  ASSERT NOT has_table_privilege(papel,'magika_private.chaves_recuperacao_journal_notificacao','SELECT,INSERT,UPDATE,DELETE,TRUNCATE');
  ASSERT NOT has_any_column_privilege(papel,'magika_private.chaves_recuperacao_journal_notificacao','SELECT,INSERT,UPDATE');
  IF papel<>'magika_custodio_journal' THEN
   ASSERT NOT pg_has_role(papel,'magika_custodio_journal','MEMBER');
   ASSERT NOT has_function_privilege(papel,'magika_custodia.provisionar_chave_journal(uuid,bytea,timestamptz)','EXECUTE');
  END IF;
 END LOOP;
 ASSERT has_function_privilege('magika_custodio_journal','magika_custodia.provisionar_chave_journal(uuid,bytea,timestamptz)','EXECUTE');
 ASSERT (SELECT relrowsecurity AND relowner='postgres'::regrole FROM pg_class
  WHERE oid='magika_private.chaves_recuperacao_journal_notificacao'::regclass);
 SELECT p.usuario_id,ss.id INTO STRICT a,s FROM magika_private.usuarios_perfis p JOIN auth.sessions ss ON ss.user_id=p.usuario_id
 WHERE p.perfil='administrador' AND p.ativo AND (ss.not_after IS NULL OR ss.not_after>clock_timestamp()) ORDER BY ss.id LIMIT 1;
 INSERT INTO auth.users(id) VALUES(operador);
 INSERT INTO auth.sessions(id,user_id,created_at,updated_at,aal) VALUES(sessao_operador,operador,now(),now(),'aal1');
 INSERT INTO magika_private.usuarios_perfis(usuario_id,perfil,ativo) VALUES(operador,'operador',true);
 -- Selecionar exclusivamente tentativas persistidas pela fixture de rotacao antes do backup.
 FOR t IN SELECT x.*,c.chave,c.vigente_ate FROM magika_private.tentativas_notificacao x
 JOIN magika_private.chaves_recuperacao_journal_notificacao c ON c.worker_id=x.worker_id AND c.vigente_desde<=x.marcador AND (c.vigente_ate IS NULL OR c.vigente_ate>x.marcador)
 JOIN public.notificacoes no ON no.id=x.notificacao_id JOIN public.alunos al ON al.id=no.aluno_id
 WHERE al.nome='Fixture custodia' ORDER BY x.tentativa
 LOOP
  n:=n+1;
  IF t.vigente_ate IS NOT NULL THEN vigencias:=vigencias+1; END IF;
  conteudo:=jsonb_build_object('versao',1,'ambiente','PRODUCAO','execucaoId',NULL,'tentativaId',t.id,
   'notificacaoId',t.notificacao_id,'workerId',t.worker_id,'sessaoId',t.sessao_id,'messageId',t.referencia_transporte,
   'fase','preparada','observadoEm','2026-12-03T00:00:00.000Z')::text;
  EXECUTE format('SELECT encode(%1$I.hmac(convert_to($1||$2,''UTF8''),$3,''sha256''),''hex'')',esquema)
   INTO assinatura USING E'magika:notificacao:v1\n',conteudo,t.chave;
  assinatura_errada:=CASE WHEN left(assinatura,1)='0' THEN '1' ELSE '0' END||substr(assinatura,2);
  PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',a,'role','authenticated','session_id',s)::text,true);
  SET LOCAL ROLE authenticated;
  r:=public.crm_recuperar_evidencia_journal_notificacao(t.id,conteudo,assinatura);
  ASSERT r->>'resultado'='ja_registrada','Replay de evidencia restaurada divergente';
  ASSERT r->>'evidencia_id' IS NOT NULL;
  BEGIN PERFORM public.crm_recuperar_evidencia_journal_notificacao(t.id,conteudo,assinatura_errada);
   RAISE EXCEPTION 'Assinatura invalida aceita'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
  BEGIN PERFORM magika_custodia.provisionar_chave_journal(t.worker_id,t.chave,clock_timestamp());
   RAISE EXCEPTION 'Administrador CRM provisionou chave'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  RESET ROLE;
  PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',operador,'role','authenticated','session_id',sessao_operador)::text,true);
  SET LOCAL ROLE authenticated;
  BEGIN PERFORM public.crm_recuperar_evidencia_journal_notificacao(t.id,conteudo,assinatura);
   RAISE EXCEPTION 'Operador recuperou evidencia'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  RESET ROLE;
  ASSERT (SELECT status FROM public.notificacoes WHERE id=t.notificacao_id)='resultado_indeterminado';
 END LOOP;
 ASSERT n=2 AND vigencias=1,'Fixture historica incompleta';
END $teste$;
ROLLBACK;
