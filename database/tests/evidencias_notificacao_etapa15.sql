BEGIN;
DO $$
DECLARE a uuid:=gen_random_uuid(); o uuid:=gen_random_uuid(); u uuid:=gen_random_uuid(); aluno uuid:=gen_random_uuid(); n uuid:=gen_random_uuid(); t uuid:=gen_random_uuid(); i uuid:=gen_random_uuid(); e uuid:=gen_random_uuid(); r jsonb;
BEGIN
 INSERT INTO auth.users(id) VALUES(a),(o),(u);
 INSERT INTO magika_private.usuarios_perfis(usuario_id,perfil,ativo) VALUES(a,'administrador',true),(o,'operador',true);
 INSERT INTO public.alunos(id,nome,telefone) VALUES(aluno,'Fixture evidencias','+5581999900999');
 INSERT INTO public.notificacoes(id,aluno_id,tipo,canal,status,chave_evento,mensagem) VALUES(n,aluno,'mensagem_manual','whatsapp','resultado_indeterminado',n::text,'Fixture');
 INSERT INTO magika_private.tentativas_notificacao(id,notificacao_id,tentativa,usuario_id,worker_id,sessao_id,transporte,marcador,referencia_transporte)
 VALUES(t,n,1,u,gen_random_uuid(),gen_random_uuid(),'whatsapp',now(),upper(replace(t::text,'-','')));
 INSERT INTO magika_private.evidencias_notificacao(id,tentativa_id,autor_id,origem,fase,referencia_transporte,digest,observado_em)
 VALUES(e,t,u,'journal_worker','preparada',upper(replace(t::text,'-','')),repeat('a',64),now());
 BEGIN UPDATE magika_private.evidencias_notificacao SET digest=repeat('b',64) WHERE id=e; RAISE EXCEPTION 'edicao permitida'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',o,'role','authenticated')::text,true);
 SET LOCAL ROLE authenticated;
 r:=public.crm_consultar_historico_notificacao(n);
 ASSERT jsonb_array_length(r->'tentativas')=1;
 ASSERT jsonb_array_length(r->'tentativas'->0->'evidencias')=1;
 ASSERT public.crm_solicitar_investigacao_notificacao(i,n,t,'Investigacao de fixture')=i;
 ASSERT public.crm_solicitar_investigacao_notificacao(i,n,t,'Investigacao de fixture')=i;
 BEGIN PERFORM public.crm_decidir_investigacao_notificacao(i,'inconclusivo','Justificativa de fixture',ARRAY[e]); RAISE EXCEPTION 'operador decidiu'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 RESET ROLE;
 PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',a,'role','authenticated')::text,true);
 SET LOCAL ROLE authenticated;
 ASSERT public.crm_decidir_investigacao_notificacao(i,'inconclusivo','Justificativa de fixture',ARRAY[e])=i;
 ASSERT public.crm_decidir_investigacao_notificacao(i,'inconclusivo','Justificativa de fixture',ARRAY[e])=i;
 BEGIN PERFORM public.crm_decidir_investigacao_notificacao(i,'enviado','Justificativa de fixture',ARRAY[e]); RAISE EXCEPTION 'decisao conclusiva permitida'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN PERFORM public.crm_decidir_investigacao_notificacao(i,'inconclusivo','Justificativa diferente',ARRAY[e]); RAISE EXCEPTION 'decisao divergente permitida'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN PERFORM public.crm_decidir_investigacao_notificacao(i,'inconclusivo','Justificativa de fixture',ARRAY[gen_random_uuid()]); RAISE EXCEPTION 'evidencia divergente permitida'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 RESET ROLE;
 ASSERT (SELECT status FROM public.notificacoes WHERE id=n)='resultado_indeterminado';
 ASSERT (SELECT count(*) FROM magika_private.decisoes_notificacao WHERE investigacao_id=i)=1;
 PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',u,'role','authenticated')::text,true);
 SET LOCAL ROLE authenticated;
 BEGIN PERFORM public.crm_consultar_historico_notificacao(n); RAISE EXCEPTION 'consulta indevida'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 RESET ROLE;
END $$;
ROLLBACK;
