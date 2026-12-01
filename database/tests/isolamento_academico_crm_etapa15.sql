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
 aluno uuid; produto uuid; matricula uuid; pgid uuid; pagamentos uuid[]:=ARRAY[]::uuid[];
 mes text:=to_char(now() at time zone 'America/Sao_Paulo','YYYY-MM'); financeiro jsonb;
 tabela text; total bigint; preservados jsonb:='{}'; preservados_depois jsonb:='{}'; linhas jsonb;
 criado uuid; titulo text;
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
  INSERT INTO public.alunos(nome,telefone,execucao_integracao_id) VALUES(nomes[i],'+55817000888'||i,esc) RETURNING id INTO aluno;
  INSERT INTO public.produtos(curso_id,turma_id,nome,tipo,duracao_dias,execucao_integracao_id)
  VALUES(curso,turma,nomes[i],'matricula_turma',30,esc) RETURNING id INTO produto;
  INSERT INTO public.matriculas(aluno_id,curso_id,turma_id,produto_id,status,execucao_integracao_id)
  VALUES(aluno,curso,turma,produto,'solicitada',esc) RETURNING id INTO matricula;
  INSERT INTO public.pagamentos(aluno_id,matricula_id,produto_id,valor,status,moeda,execucao_integracao_id)
  VALUES(aluno,matricula,produto,111*i,'aprovado','BRL',esc) RETURNING id INTO pgid;
  pagamentos:=array_append(pagamentos,pgid);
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
  IF NOT EXISTS(SELECT 1 FROM jsonb_array_elements(dados->'payments') p WHERE p->>'pagamento_id'=pagamentos[1]::text AND (p->>'valor')::numeric=111)
    OR EXISTS(SELECT 1 FROM jsonb_array_elements(dados->'payments') p WHERE p->>'pagamento_id' IN(pagamentos[2]::text,pagamentos[3]::text)) THEN
    RAISE EXCEPTION 'Dashboard financeiro fora do escopo';
  END IF;
  SELECT p INTO STRICT financeiro FROM jsonb_array_elements(relatorio->'pagamentos_mensais') p WHERE p->>'mes'=mes;
  IF (financeiro->>'valor_brl')::numeric IS DISTINCT FROM 111::numeric OR (financeiro->>'quantidade')::integer IS DISTINCT FROM 1 THEN
    RAISE EXCEPTION 'Total financeiro fora do escopo: %',financeiro;
  END IF;
  dados:=public.crm_curso_conteudo_mvp(cursos[1]);
  IF position(aulas[1]::text in dados::text)=0 THEN RAISE EXCEPTION 'Conteudo operacional ausente'; END IF;
  titulo:='Edicao legitima '||perfil::text;
  IF public.crm_curso_salvar_mvp(jsonb_build_object('id',cursos[1],'nome',nomes[1],'formato','turma','descricao',titulo,'categoria_id',categorias[1])) IS DISTINCT FROM cursos[1] THEN
   RAISE EXCEPTION 'Edicao legitima de curso falhou';
  END IF;
  criado:=public.crm_curso_item_salvar_mvp('modulo',jsonb_build_object('curso_id',cursos[1],'titulo',titulo));
  IF criado IS NULL OR public.crm_curso_item_atualizar_mvp('aula',jsonb_build_object('id',aulas[1],'curso_id',cursos[1],'titulo',titulo)) IS DISTINCT FROM aulas[1] THEN
   RAISE EXCEPTION 'Edicao legitima de conteudo falhou';
  END IF;
  dados:=public.crm_curso_conteudo_mvp(cursos[1]);
  IF position(titulo in dados::text)=0 OR position(criado::text in dados::text)=0 THEN RAISE EXCEPTION 'Conteudo legitimo nao persistiu'; END IF;
  IF perfil=admin_crm THEN
   PERFORM public.crm_curso_publicacao_mvp(cursos[1],'publicado');
  ELSE
   BEGIN
    PERFORM public.crm_curso_publicacao_mvp(cursos[1],'pausado');
    RAISE EXCEPTION USING ERRCODE='P9011',MESSAGE='Operador publicou indevidamente';
   EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  END IF;
  IF NOT EXISTS(SELECT 1 FROM jsonb_array_elements(public.crm_cursos_listar_mvp()) c
   WHERE c->>'id'=cursos[1]::text AND c->>'status_publicacao'='publicado' AND c->>'descricao'=titulo) THEN
   RAISE EXCEPTION 'Edicao ou publicacao legitima nao persistiu';
  END IF;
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
 -- Snapshot de todos os registros fora de A nas tabelas com coluna de escopo.
 FOR tabela IN SELECT table_name FROM information_schema.columns WHERE table_schema='public' AND column_name='execucao_integracao_id' ORDER BY table_name LOOP
  EXECUTE format('SELECT coalesce(jsonb_agg(to_jsonb(t) ORDER BY to_jsonb(t)::text),''[]''::jsonb) FROM public.%I t WHERE execucao_integracao_id IS DISTINCT FROM $1',tabela) INTO linhas USING a;
  preservados:=preservados||jsonb_build_object(tabela,linhas);
 END LOOP;
 SET LOCAL ROLE magika_integracao;
 PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',admin_int,'role','magika_integracao')::text,true);
 PERFORM public.solicitar_encerramento_integracao(a);
 dados:=public.previsualizar_limpeza_integracao(a);
 IF dados->'permitida' IS DISTINCT FROM 'true'::jsonb THEN RAISE EXCEPTION 'Limpeza nao permitida: %',dados; END IF;
 FOREACH tabela IN ARRAY ARRAY['curso_categorias','curso_modulos','curso_aulas','curso_materiais','curso_midias','turma_encontros'] LOOP
  IF (dados->'registros'->>tabela)::integer IS DISTINCT FROM 1 THEN RAISE EXCEPTION 'Inventario academico divergente: %',tabela; END IF;
 END LOOP;
 dados:=public.limpar_fixture_integracao(a);
 IF dados->>'status' IS DISTINCT FROM 'encerrada' THEN RAISE EXCEPTION 'Limpeza falhou: %',dados; END IF;
 IF public.limpar_fixture_integracao(a)->>'status' IS DISTINCT FROM 'ja_encerrada' THEN RAISE EXCEPTION 'Limpeza nao idempotente'; END IF;
 RESET ROLE;
 FOR tabela IN SELECT table_name FROM information_schema.columns WHERE table_schema='public' AND column_name='execucao_integracao_id' ORDER BY table_name LOOP
  EXECUTE format('SELECT count(*) FROM public.%I WHERE execucao_integracao_id=$1',tabela) INTO total USING a;
  IF total<>0 THEN RAISE EXCEPTION 'Residuos apos limpeza: %',tabela; END IF;
  EXECUTE format('SELECT coalesce(jsonb_agg(to_jsonb(t) ORDER BY to_jsonb(t)::text),''[]''::jsonb) FROM public.%I t WHERE execucao_integracao_id IS DISTINCT FROM $1',tabela) INTO linhas USING a;
  preservados_depois:=preservados_depois||jsonb_build_object(tabela,linhas);
 END LOOP;
 IF preservados IS DISTINCT FROM preservados_depois THEN RAISE EXCEPTION 'Limpeza alterou escopos preservados'; END IF;
 RAISE NOTICE 'OK: operacoes legitimas, financeiro e limpeza seletiva nos tres escopos';
END $teste$;
ROLLBACK;
