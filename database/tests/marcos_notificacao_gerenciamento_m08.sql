-- Executar exclusivamente em laboratório descartável após aplicar a candidata.
BEGIN;
INSERT INTO auth.users(id) VALUES
 ('a8050000-0000-4000-8000-000000000001'),
 ('a8050000-0000-4000-8000-000000000002'),
 ('a8050000-0000-4000-8000-000000000003'),
 ('a8050000-0000-4000-8000-000000000004');
INSERT INTO magika_private.usuarios_perfis(usuario_id,perfil,ativo) VALUES
 ('a8050000-0000-4000-8000-000000000001','administrador',true),
 ('a8050000-0000-4000-8000-000000000002','operador',true),
 ('a8050000-0000-4000-8000-000000000003','operador',false);
SET LOCAL ROLE authenticated;
DO $teste$
DECLARE v jsonb; v_id uuid; v_rev bigint; v_ator uuid;
BEGIN
 PERFORM set_config('request.jwt.claims',jsonb_build_object('sub','a8050000-0000-4000-8000-000000000002','role','authenticated')::text,true);
 v:=public.crm_marco_notificacao_salvar(NULL,NULL,'Marco de teste',7,ARRAY[7,1,3,3],NULL,false);
 v_id:=(v->>'id')::uuid;
 v_rev:=(v->>'revisao')::bigint;
 IF v->'dias' IS DISTINCT FROM '[1,3,7]'::jsonb OR v_rev<>1 THEN RAISE EXCEPTION 'Dias ou revisão inválidos'; END IF;
 v:=public.crm_marco_notificacao_salvar(v_id,v_rev,'Marco de teste',7,ARRAY[1,7],'Olá {nome_aluno}',true);
 IF v->>'ativo'<>'true' OR (v->>'revisao')::bigint<>2 THEN RAISE EXCEPTION 'Ativação falhou'; END IF;
 BEGIN
  PERFORM public.crm_marco_notificacao_salvar(v_id,1,'Concorrência',7,ARRAY[1],NULL,false);
  RAISE EXCEPTION 'Revisão antiga aceita';
 EXCEPTION WHEN serialization_failure THEN NULL; END;
 BEGIN
  PERFORM public.crm_marco_notificacao_salvar(NULL,NULL,'D0',7,ARRAY[0],NULL,false);
  RAISE EXCEPTION 'D0 aceito';
 EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN
  PERFORM public.crm_marco_notificacao_salvar(NULL,NULL,'Fora da janela',7,ARRAY[8],NULL,false);
  RAISE EXCEPTION 'Dia fora da antecedência aceito';
 EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN
  PERFORM public.crm_marco_notificacao_salvar(NULL,NULL,'Vazio',7,ARRAY[]::integer[],NULL,true);
  RAISE EXCEPTION 'Marco ativo vazio aceito';
 EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN
  PERFORM public.crm_marco_notificacao_excluir(v_id,2);
  RAISE EXCEPTION 'Operador excluiu marco';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN
  PERFORM public.crm_marco_notificacao_historico(v_id);
  RAISE EXCEPTION 'Operador acessou auditoria administrativa';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN
  PERFORM 1 FROM magika_private.marcos_notificacao;
  RAISE EXCEPTION 'Acesso direto permitido';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 FOREACH v_ator IN ARRAY ARRAY['a8050000-0000-4000-8000-000000000003','a8050000-0000-4000-8000-000000000004']::uuid[] LOOP
  PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',v_ator,'role','authenticated')::text,true);
  BEGIN
   PERFORM public.crm_marcos_notificacao_listar();
   RAISE EXCEPTION 'Identidade não autorizada';
  EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 END LOOP;
 PERFORM set_config('request.jwt.claims',jsonb_build_object('sub','a8050000-0000-4000-8000-000000000001','role','authenticated')::text,true);
 v:=public.crm_marco_notificacao_excluir(v_id,2);
 IF v->>'ativo'<>'false' OR v->>'excluido_em' IS NULL THEN RAISE EXCEPTION 'Exclusão lógica falhou'; END IF;
 IF EXISTS(SELECT 1 FROM jsonb_array_elements(public.crm_marcos_notificacao_listar()) m WHERE m->>'id'=v_id::text) THEN RAISE EXCEPTION 'Excluído listado'; END IF;
 v:=public.crm_marco_notificacao_historico(v_id);
 IF jsonb_array_length(v)<>3 THEN RAISE EXCEPTION 'Histórico incompleto'; END IF;
END $teste$;
RESET ROLE;
ROLLBACK;
