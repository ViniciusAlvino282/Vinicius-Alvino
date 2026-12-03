BEGIN;
DO $$
DECLARE
 a uuid:=gen_random_uuid(); u uuid:=gen_random_uuid(); s uuid:=gen_random_uuid(); w uuid:=gen_random_uuid();
 aluno uuid:=gen_random_uuid(); n uuid:=gen_random_uuid(); t1 uuid:=gen_random_uuid(); t2 uuid:=gen_random_uuid();
 sessao_worker uuid:=gen_random_uuid(); outro_worker uuid:=gen_random_uuid();
 antiga bytea:=sha256(convert_to(gen_random_uuid()::text,'UTF8'));
 nova bytea:=sha256(convert_to(gen_random_uuid()::text,'UTF8'));
 inicio timestamptz:=clock_timestamp()-interval '2 days';
 corte timestamptz;
 esquema text;
 conteudo text; sig_valida text; sig_divergente text;
 tentativa uuid; chave_certa bytea; chave_errada bytea; papel text;
BEGIN
 FOREACH papel IN ARRAY ARRAY['anon','authenticated','service_role','authenticator','supabase_auth_admin',
                             'magika_integracao','magika_integracao_api','magika_simulador','magika_custodio_journal']
 LOOP
  ASSERT NOT has_table_privilege(papel,'magika_private.chaves_recuperacao_journal_notificacao','SELECT,INSERT,UPDATE,DELETE,TRUNCATE');
  ASSERT NOT has_any_column_privilege(papel,'magika_private.chaves_recuperacao_journal_notificacao','SELECT,INSERT,UPDATE');
  IF papel<>'magika_custodio_journal' THEN
   ASSERT NOT pg_has_role(papel,'magika_custodio_journal','MEMBER');
   ASSERT NOT has_function_privilege(papel,'magika_custodia.provisionar_chave_journal(uuid,bytea,timestamptz)','EXECUTE');
  END IF;
 END LOOP;
 ASSERT (SELECT relrowsecurity AND relowner=(SELECT oid FROM pg_roles WHERE rolname=current_user)
  FROM pg_class WHERE oid='magika_private.chaves_recuperacao_journal_notificacao'::regclass);
 ASSERT (SELECT NOT rolcanlogin AND NOT rolsuper AND NOT rolbypassrls FROM pg_roles WHERE rolname='magika_custodio_journal');
 INSERT INTO auth.users(id) VALUES(a),(u);
 INSERT INTO auth.sessions(id,user_id,created_at,updated_at,aal) VALUES(s,a,now(),now(),'aal1');
 INSERT INTO magika_private.usuarios_perfis(usuario_id,perfil,ativo) VALUES(a,'administrador',true);
 INSERT INTO public.alunos(id,nome,telefone) VALUES(aluno,'Fixture custodia','+5581999900993');
 INSERT INTO public.notificacoes(id,aluno_id,tipo,canal,status,chave_evento,mensagem)
 VALUES(n,aluno,'mensagem_manual','whatsapp','resultado_indeterminado',n::text,'Fixture');

 SET LOCAL ROLE magika_custodio_journal;
 PERFORM magika_custodia.provisionar_chave_journal(w,antiga,inicio);
 PERFORM magika_custodia.provisionar_chave_journal(w,antiga,inicio);
 corte:=clock_timestamp()+interval '250 ms';
 PERFORM magika_custodia.provisionar_chave_journal(w,nova,corte);
 BEGIN PERFORM magika_custodia.provisionar_chave_journal(outro_worker,antiga,inicio);
  RAISE EXCEPTION 'Chave compartilhada indevidamente'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN PERFORM c.chave FROM magika_private.chaves_recuperacao_journal_notificacao c;
  RAISE EXCEPTION 'Custodiante leu segredo'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 RESET ROLE;
 PERFORM pg_sleep_until(corte);
 ASSERT (SELECT count(*) FROM magika_private.chaves_recuperacao_journal_notificacao WHERE worker_id=w)=2;
 ASSERT (SELECT vigente_ate FROM magika_private.chaves_recuperacao_journal_notificacao WHERE worker_id=w AND vigente_desde=inicio)=corte;
 INSERT INTO magika_private.tentativas_notificacao(id,notificacao_id,tentativa,usuario_id,worker_id,sessao_id,transporte,marcador,referencia_transporte)
 VALUES(t1,n,1,u,w,sessao_worker,'whatsapp',inicio+interval '1 hour',upper(replace(t1::text,'-',''))),
       (t2,n,2,u,w,sessao_worker,'whatsapp',corte,upper(replace(t2::text,'-','')));
 SELECT ns.nspname INTO STRICT esquema FROM pg_extension ex JOIN pg_namespace ns ON ns.oid=ex.extnamespace WHERE ex.extname='pgcrypto';
 PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',a,'role','authenticated','session_id',s)::text,true);
 FOREACH tentativa IN ARRAY ARRAY[t1,t2] LOOP
  chave_certa:=CASE WHEN tentativa=t1 THEN antiga ELSE nova END;
  chave_errada:=CASE WHEN tentativa=t1 THEN nova ELSE antiga END;
  conteudo:=jsonb_build_object('versao',1,'ambiente','PRODUCAO','execucaoId',NULL,'tentativaId',tentativa,
   'notificacaoId',n,'workerId',w,'sessaoId',sessao_worker,'messageId',upper(replace(tentativa::text,'-','')),
   'fase','preparada','observadoEm','2026-12-03T00:00:00.000Z')::text;
  EXECUTE format('SELECT encode(%1$I.hmac(convert_to($1||$2,''UTF8''),$3,''sha256''),''hex''),
                         encode(%1$I.hmac(convert_to($1||$2,''UTF8''),$4,''sha256''),''hex'')',esquema)
   INTO sig_valida,sig_divergente USING E'magika:notificacao:v1\n',conteudo,chave_certa,chave_errada;
  SET LOCAL ROLE authenticated;
  BEGIN PERFORM magika_custodia.provisionar_chave_journal(w,chave_errada,inicio);
   RAISE EXCEPTION 'Administrador CRM provisionou chave'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  BEGIN PERFORM public.crm_recuperar_evidencia_journal_notificacao(tentativa,conteudo,sig_divergente);
   RAISE EXCEPTION 'Evidencia de outra vigencia aceita'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
  ASSERT (public.crm_recuperar_evidencia_journal_notificacao(tentativa,conteudo,sig_valida)->>'resultado')='registrada';
  RESET ROLE;
 END LOOP;
 ASSERT (SELECT status FROM public.notificacoes WHERE id=n)='resultado_indeterminado';
END $$;
ROLLBACK;
