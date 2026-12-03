BEGIN;
DO $$
DECLARE
 a uuid:=gen_random_uuid(); o uuid:=gen_random_uuid(); u uuid:=gen_random_uuid();
 s uuid:=gen_random_uuid(); w uuid:=gen_random_uuid(); ws uuid:=gen_random_uuid();
 aluno uuid:=gen_random_uuid(); n uuid:=gen_random_uuid(); t uuid:=gen_random_uuid(); legado uuid:=gen_random_uuid();
 chave bytea:=sha256(convert_to(gen_random_uuid()::text,'UTF8'));
 msg text:=upper(replace(t::text,'-','')); registro jsonb;
 preparacao text; retorno text; divergente text;
 sig_p text; sig_r text; sig_d text; r jsonb; evidencia uuid;
 esquema text;
BEGIN
 INSERT INTO auth.users(id) VALUES(a),(o),(u);
 INSERT INTO auth.sessions(id,user_id,created_at,updated_at,aal) VALUES(s,a,now(),now(),'aal1');
 INSERT INTO magika_private.usuarios_perfis(usuario_id,perfil,ativo) VALUES(a,'administrador',true),(o,'operador',true);
 INSERT INTO public.alunos(id,nome,telefone) VALUES(aluno,'Fixture de recuperacao','+5581999900988');
 INSERT INTO public.notificacoes(id,aluno_id,tipo,canal,status,chave_evento,mensagem)
 VALUES(n,aluno,'mensagem_manual','whatsapp','resultado_indeterminado',n::text,'Fixture');
 INSERT INTO magika_private.tentativas_notificacao(id,notificacao_id,tentativa,usuario_id,worker_id,sessao_id,transporte,marcador,referencia_transporte)
 VALUES(t,n,2,u,w,ws,'whatsapp',now()-interval '1 day',msg),
       (legado,n,1,u,w,ws,'whatsapp',now()-interval '2 days',NULL);
 INSERT INTO magika_private.chaves_recuperacao_journal_notificacao VALUES(w,chave);
 SELECT ns.nspname INTO STRICT esquema FROM pg_extension ex JOIN pg_namespace ns ON ns.oid=ex.extnamespace WHERE ex.extname='pgcrypto';
 registro:=jsonb_build_object('versao',1,'ambiente','PRODUCAO','execucaoId',NULL,'tentativaId',t,
  'notificacaoId',n,'workerId',w,'sessaoId',ws,'messageId',msg,'fase','preparada','observadoEm','2026-12-01T10:00:00.000Z');
 preparacao:=registro::text;
 retorno:=(registro||'{"fase":"retorno_local","observadoEm":"2026-12-01T10:00:01.000Z"}'::jsonb)::text;
 divergente:=(registro||jsonb_build_object('sessaoId',gen_random_uuid()))::text;
 EXECUTE format('SELECT encode(%I.hmac(convert_to($1||$2,''UTF8''),$3,''sha256''),''hex'')',esquema)
 INTO sig_p USING E'magika:notificacao:v1\n',preparacao,chave;
 EXECUTE format('SELECT encode(%I.hmac(convert_to($1||$2,''UTF8''),$3,''sha256''),''hex'')',esquema)
 INTO sig_r USING E'magika:notificacao:v1\n',retorno,chave;
 EXECUTE format('SELECT encode(%I.hmac(convert_to($1||$2,''UTF8''),$3,''sha256''),''hex'')',esquema)
 INTO sig_d USING E'magika:notificacao:v1\n',divergente,chave;

 SET LOCAL ROLE authenticated;
 PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',o,'role','authenticated')::text,true);
 BEGIN PERFORM public.crm_recuperar_evidencia_journal_notificacao(t,preparacao,sig_p);
  RAISE EXCEPTION 'Operador ingeriu journal'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',a,'role','authenticated','session_id',s)::text,true);
 BEGIN PERFORM public.crm_recuperar_evidencia_journal_notificacao(t,divergente,sig_p);
  RAISE EXCEPTION 'Envelope adulterado aceito'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 ASSERT (public.crm_recuperar_evidencia_journal_notificacao(t,retorno,sig_r)->>'resultado')='fora_de_ordem';
 ASSERT (public.crm_recuperar_evidencia_journal_notificacao(t,divergente,sig_d)->>'resultado')='conflito';
 ASSERT (public.crm_recuperar_evidencia_journal_notificacao(legado,preparacao,sig_p)->>'resultado')='legado_sem_reserva';
 r:=public.crm_recuperar_evidencia_journal_notificacao(t,preparacao,sig_p);
 ASSERT r->>'resultado'='registrada';
 evidencia:=(r->>'evidencia_id')::uuid;
 ASSERT public.crm_recuperar_evidencia_journal_notificacao(t,preparacao,sig_p)=
  jsonb_build_object('resultado','ja_registrada','evidencia_id',evidencia);
 ASSERT (public.crm_recuperar_evidencia_journal_notificacao(t,retorno,sig_r)->>'resultado')='registrada';
 ASSERT (public.crm_recuperar_evidencia_journal_notificacao(t,divergente,sig_d)->>'resultado')='conflito';
 BEGIN PERFORM c.chave FROM magika_private.chaves_recuperacao_journal_notificacao c;
  RAISE EXCEPTION 'Chave acessivel pela API'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 RESET ROLE;
 ASSERT (SELECT count(*) FROM magika_private.evidencias_notificacao WHERE tentativa_id=t AND autor_id=u)=2;
 ASSERT (SELECT count(*) FROM magika_private.auditoria_recuperacao_journal_notificacao WHERE tentativa_id=t AND resultado='conflito' AND administrador_id=a)=1;
 ASSERT (SELECT status='resultado_indeterminado' AND lease_token IS NULL FROM public.notificacoes WHERE id=n);
 ASSERT NOT EXISTS(SELECT 1 FROM auth.sessions WHERE id=ws);
 DELETE FROM auth.sessions WHERE id=s;
 SET LOCAL ROLE authenticated;
 BEGIN PERFORM public.crm_recuperar_evidencia_journal_notificacao(t,preparacao,sig_p);
  RAISE EXCEPTION 'Sessao administrativa revogada ingeriu journal'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 RESET ROLE;
END $$;
ROLLBACK;
