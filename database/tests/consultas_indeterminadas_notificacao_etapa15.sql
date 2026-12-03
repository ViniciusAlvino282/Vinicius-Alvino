BEGIN;
DO $$
DECLARE
 a uuid:=gen_random_uuid(); u uuid:=gen_random_uuid(); aluno uuid:=gen_random_uuid();
 n uuid:=gen_random_uuid(); legado uuid:=gen_random_uuid(); t uuid:=gen_random_uuid(); w uuid:=gen_random_uuid();
 referencia text:=upper(replace(t::text,'-','')); i uuid:=gen_random_uuid(); cursor_id uuid; r jsonb;
BEGIN
 INSERT INTO auth.users(id) VALUES(a),(u);
 INSERT INTO magika_private.usuarios_perfis(usuario_id,perfil,ativo) VALUES(a,'operador',true);
 INSERT INTO public.alunos(id,nome,telefone) VALUES(aluno,'Fixture de consultas','+5581999900977');
 INSERT INTO public.notificacoes(id,aluno_id,tipo,canal,status,chave_evento,mensagem)
 VALUES(n,aluno,'mensagem_manual','whatsapp','resultado_indeterminado',n::text,'Fixture'),
       (legado,aluno,'mensagem_manual','whatsapp','resultado_indeterminado',legado::text,'Fixture');
 INSERT INTO magika_private.tentativas_notificacao(id,notificacao_id,tentativa,usuario_id,worker_id,sessao_id,transporte,marcador,referencia_transporte)
 VALUES(t,n,1,u,w,gen_random_uuid(),'whatsapp',now(),referencia);
 PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',a,'role','authenticated')::text,true);
 SET LOCAL ROLE authenticated;
 ASSERT (SELECT notificacao_id FROM public.crm_listar_notificacoes_indeterminadas('insuficiente'))=n;
 ASSERT (SELECT notificacao_id FROM public.crm_listar_notificacoes_indeterminadas('legado'))=legado;
 SELECT notificacao_id INTO STRICT cursor_id FROM public.crm_listar_notificacoes_indeterminadas(NULL,1);
 ASSERT (SELECT notificacao_id FROM public.crm_listar_notificacoes_indeterminadas(NULL,1,cursor_id))>cursor_id;
 ASSERT public.crm_solicitar_investigacao_notificacao(i,n,t,'Investigacao de fixture')=i;
 BEGIN PERFORM public.crm_listar_notificacoes_indeterminadas(NULL,101);
  RAISE EXCEPTION 'Limite invalido aceito'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 RESET ROLE;
 INSERT INTO magika_private.evidencias_notificacao(tentativa_id,autor_id,origem,fase,referencia_transporte,digest,observado_em)
 SELECT t,u,'registro_administrativo','observacao',referencia,encode(sha256(convert_to(g::text,'UTF8')),'hex'),now()
 FROM generate_series(1,24) g;
 INSERT INTO magika_private.decisoes_notificacao(investigacao_id,administrador_id,resultado,justificativa,evidencias)
 VALUES(i,a,'inconclusivo','Decisao sintetica',ARRAY[]::uuid[]);
 INSERT INTO magika_private.auditoria_recuperacao_journal_notificacao(tentativa_id,fase,digest,resultado,administrador_id)
 VALUES(t,'preparada',repeat('a',64),'conflito',a);
 SET LOCAL ROLE authenticated;
 ASSERT (SELECT tentativa_id FROM public.crm_listar_notificacoes_indeterminadas('conflitante'))=t;
 ASSERT (SELECT dados->>'referencia_transporte' FROM public.crm_paginar_historico_notificacao(n,'tentativas'))=referencia;
 ASSERT (SELECT dados->>'resultado' FROM public.crm_paginar_historico_notificacao(n,'decisoes'))='inconclusivo';
 ASSERT (SELECT item_id FROM public.crm_paginar_historico_notificacao(n,'investigacoes'))=i;
 ASSERT (SELECT count(*) FROM public.crm_paginar_historico_notificacao(legado,'evidencias',t))=0;
 ASSERT (SELECT count(*) FROM public.crm_paginar_historico_notificacao(n,'evidencias',t))=24;
 SELECT item_id INTO STRICT cursor_id FROM public.crm_paginar_historico_notificacao(n,'evidencias',t,1);
 ASSERT (SELECT count(*) FROM public.crm_paginar_historico_notificacao(n,'evidencias',t,100,cursor_id))=23;
 r:=public.crm_consultar_historico_notificacao(n);
 ASSERT jsonb_array_length(r->'tentativas'->0->'evidencias')=20;
 ASSERT jsonb_array_length(r->'investigacoes')=1;
 PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',u,'role','authenticated')::text,true);
 BEGIN PERFORM public.crm_listar_notificacoes_indeterminadas();
  RAISE EXCEPTION 'Listagem indevida'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM public.crm_paginar_historico_notificacao(n,'tentativas');
  RAISE EXCEPTION 'Historico indevido'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 RESET ROLE;
END $$;
ROLLBACK;
