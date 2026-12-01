-- Somente clone descartavel de composicao. Tudo revertido.
BEGIN;
DO $teste$
DECLARE
 admin_crm uuid:=gen_random_uuid(); operador uuid:=gen_random_uuid();
 admin_int uuid:=gen_random_uuid(); a uuid:=gen_random_uuid(); b uuid:=gen_random_uuid();
 esc uuid; categoria uuid; curso uuid; modulo uuid; aula uuid; turma uuid;
 recibo jsonb; nomes text[]:=ARRAY['CRM operacional fixture','CRM integracao A fixture','CRM integracao B fixture'];
 cursos uuid[]:=ARRAY[]::uuid[]; modulos uuid[]:=ARRAY[]::uuid[]; aulas uuid[]:=ARRAY[]::uuid[];
 categorias uuid[]:=ARRAY[]::uuid[]; perfil uuid; dados jsonb; relatorio jsonb;
 antes jsonb; depois jsonb; i integer; j integer;
BEGIN
 IF current_database() !~ '^magika_adaptador_[a-f0-9]{8}$'
 OR EXISTS(SELECT 1 FROM pg_constraint WHERE conname='integracao_bloqueada') THEN
  RAISE EXCEPTION 'Teste exige clone descartavel com fixtures habilitadas';
 END IF;
 INSERT INTO auth.users(id) VALUES(admin_crm),(operador),(admin_int);
 INSERT INTO magika_private.usuarios_perfis(usuario_id,perfil,ativo)
 VALUES(admin_crm,'administrador',true),(operador,'operador',true);
 INSERT INTO integracao_privada.identidades(usuario_id,papel) VALUES(admin_int,'administrador');
 SET LOCAL ROLE magika_integracao;
 PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',admin_int,'role','magika_integracao')::text,true);
 PERFORM public.criar_execucao_integracao(a,'Fixture academica A');
 PERFORM public.criar_execucao_integracao(b,'Fixture academica B');
 RESET ROLE;
 FOR i IN 1..3 LOOP
  esc:=CASE i WHEN 1 THEN NULL WHEN 2 THEN a ELSE b END;
  INSERT INTO public.curso_categorias(nome,slug,execucao_integracao_id) VALUES(nomes[i],'fixture-crm-'||i,esc) RETURNING id INTO categoria;
  INSERT INTO public.cursos(nome,formato,categoria_id,execucao_integracao_id) VALUES(nomes[i],'turma',categoria,esc) RETURNING id INTO curso;
  INSERT INTO public.curso_modulos(curso_id,titulo,execucao_integracao_id) VALUES(curso,nomes[i],esc) RETURNING id INTO modulo;
  INSERT INTO public.curso_aulas(modulo_id,titulo,execucao_integracao_id) VALUES(modulo,nomes[i],esc) RETURNING id INTO aula;
  INSERT INTO public.curso_materiais(curso_id,aula_id,titulo,tipo,url_externa,execucao_integracao_id) VALUES(curso,aula,nomes[i],'link','https://example.invalid/material',esc);
  INSERT INTO public.curso_midias(curso_id,tipo,url_externa,execucao_integracao_id) VALUES(curso,'capa','https://example.invalid/capa',esc);
  INSERT INTO public.turmas(curso_id,nome,inicio_em,data_inicio,hora_inicio,execucao_integracao_id) VALUES(curso,nomes[i],now(),current_date,'20:00',esc) RETURNING id INTO turma;
  INSERT INTO public.turma_encontros(turma_id,aula_id,titulo,inicio_em,execucao_integracao_id) VALUES(turma,aula,nomes[i],now(),esc);
  cursos:=array_append(cursos,curso); modulos:=array_append(modulos,modulo); aulas:=array_append(aulas,aula); categorias:=array_append(categorias,categoria);
 END LOOP;
 BEGIN
  INSERT INTO public.curso_modulos(curso_id,titulo,execucao_integracao_id) VALUES(cursos[3],'vinculo cruzado',a);
  RAISE EXCEPTION 'FK cruzada aceita';
 EXCEPTION WHEN foreign_key_violation THEN NULL; END;
 SELECT jsonb_build_object('cursos',(SELECT jsonb_agg(to_jsonb(c) ORDER BY id) FROM public.cursos c WHERE execucao_integracao_id IS NOT NULL),
 'modulos',(SELECT jsonb_agg(to_jsonb(m) ORDER BY id) FROM public.curso_modulos m WHERE execucao_integracao_id IS NOT NULL),
 'aulas',(SELECT jsonb_agg(to_jsonb(l) ORDER BY id) FROM public.curso_aulas l WHERE execucao_integracao_id IS NOT NULL)) INTO antes;
 SET LOCAL ROLE authenticated;
 FOREACH perfil IN ARRAY ARRAY[admin_crm,operador] LOOP
  PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',perfil,'role','authenticated')::text,true);
  dados:=public.crm_cursos_listar_mvp();
  IF NOT EXISTS(SELECT 1 FROM jsonb_array_elements(dados) c WHERE c->>'id'=cursos[1]::text)
  OR EXISTS(SELECT 1 FROM jsonb_array_elements(dados) c WHERE c->>'id' IN(cursos[2]::text,cursos[3]::text) OR c ? 'execucao_integracao_id' OR c ? 'chave_escopo_integracao') THEN
   RAISE EXCEPTION 'Listagem CRM fora do contrato';
  END IF;
  dados:=public.crm_dashboard_snapshot(); relatorio:=public.crm_dashboard_relatorios();
  IF position(nomes[1] in dados::text)=0 OR position(nomes[2] in dados::text)>0 OR position(nomes[3] in dados::text)>0
   OR position(nomes[2] in relatorio::text)>0 OR position(nomes[3] in relatorio::text)>0 THEN
   RAISE EXCEPTION 'Dashboard ou relatorio vazou fixture';
  END IF;
  dados:=public.crm_curso_conteudo_mvp(cursos[1]);
  IF position(aulas[1]::text in dados::text)=0 THEN RAISE EXCEPTION 'Conteudo operacional ausente'; END IF;
  FOR j IN 2..3 LOOP
   BEGIN
    PERFORM public.crm_curso_conteudo_mvp(cursos[j]);
    RAISE EXCEPTION USING ERRCODE='P9011',MESSAGE='Leitura de curso sintetico aceita';
   EXCEPTION WHEN raise_exception OR insufficient_privilege THEN NULL; END;
   BEGIN
    PERFORM public.crm_curso_salvar_mvp(jsonb_build_object('id',cursos[j],'nome','Alteracao indevida','formato','turma'));
    RAISE EXCEPTION USING ERRCODE='P9011',MESSAGE='Edicao de curso sintetico aceita';
   EXCEPTION WHEN raise_exception OR insufficient_privilege THEN NULL; END;
   BEGIN
    PERFORM public.crm_curso_item_atualizar_mvp('aula',jsonb_build_object('id',aulas[j],'curso_id',cursos[j],'titulo','Alteracao indevida'));
    RAISE EXCEPTION USING ERRCODE='P9011',MESSAGE='Edicao de aula sintetica aceita';
   EXCEPTION WHEN raise_exception OR insufficient_privilege THEN NULL; END;
   BEGIN
    PERFORM public.crm_curso_item_salvar_mvp('modulo',jsonb_build_object('curso_id',cursos[j],'titulo','Modulo indevido'));
    RAISE EXCEPTION USING ERRCODE='P9011',MESSAGE='Cadastro em curso sintetico aceito';
   EXCEPTION WHEN raise_exception OR insufficient_privilege THEN NULL; END;
   BEGIN
    PERFORM public.crm_curso_publicacao_mvp(cursos[j],'publicado');
    RAISE EXCEPTION USING ERRCODE='P9011',MESSAGE='Publicacao sintetica aceita';
   EXCEPTION WHEN raise_exception OR insufficient_privilege THEN NULL; END;
  END LOOP;
 END LOOP;
 RESET ROLE;
 SELECT jsonb_build_object('cursos',(SELECT jsonb_agg(to_jsonb(c) ORDER BY id) FROM public.cursos c WHERE execucao_integracao_id IS NOT NULL),
 'modulos',(SELECT jsonb_agg(to_jsonb(m) ORDER BY id) FROM public.curso_modulos m WHERE execucao_integracao_id IS NOT NULL),
 'aulas',(SELECT jsonb_agg(to_jsonb(l) ORDER BY id) FROM public.curso_aulas l WHERE execucao_integracao_id IS NOT NULL)) INTO depois;
 IF antes IS DISTINCT FROM depois THEN RAISE EXCEPTION 'Negativas alteraram registros sinteticos'; END IF;
 RAISE NOTICE 'OK: tres escopos academicos, duas identidades CRM, negativas de leitura e escrita';
END $teste$;
ROLLBACK;
