-- Somente clone descartavel de composicao, ja com fixtures habilitadas.
BEGIN;
DO $teste$
DECLARE
 admin_a uuid:=gen_random_uuid(); admin_b uuid:=gen_random_uuid();
 executor_a uuid:=gen_random_uuid(); executor_b uuid:=gen_random_uuid();
 a uuid:=gen_random_uuid(); b uuid:=gen_random_uuid(); worker uuid:=gen_random_uuid();
 recibo_a jsonb; recibo_b jsonb; reserva jsonb; op uuid; lease uuid; antes jsonb; depois jsonb;
 chamada text;
 estado_antes jsonb; estado_depois jsonb;
 inclusao uuid; remocao uuid; alvo uuid;
BEGIN
 IF current_database() !~ '^magika_adaptador_[a-f0-9]{8}$'
 OR EXISTS (SELECT 1 FROM pg_constraint WHERE conname='integracao_bloqueada') THEN
  RAISE EXCEPTION 'Teste exige clone de composicao';
 END IF;
 INSERT INTO auth.users(id) VALUES (admin_a),(admin_b),(executor_a),(executor_b);
 INSERT INTO integracao_privada.identidades(usuario_id,papel) VALUES
 (admin_a,'administrador'),(admin_b,'administrador'),(executor_a,'executor'),(executor_b,'executor');
 SET LOCAL ROLE magika_integracao;
 PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',admin_a,'role','magika_integracao')::text,true);
 PERFORM public.criar_execucao_integracao(a,'Escopo A');
 recibo_a:=public.provisionar_fixture_integracao(a);
 PERFORM public.autorizar_executor_integracao(a,executor_a,clock_timestamp()+interval '1 hour');
 PERFORM public.autorizar_executor_integracao(a,executor_b,clock_timestamp()+interval '1 hour');
 PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',admin_b,'role','magika_integracao')::text,true);
 PERFORM public.criar_execucao_integracao(b,'Escopo B');
 recibo_b:=public.provisionar_fixture_integracao(b);
 PERFORM public.autorizar_executor_integracao(b,executor_b,clock_timestamp()+interval '1 hour');
 IF recibo_a->>'status' IS DISTINCT FROM 'provisionada' OR recibo_b->>'status' IS DISTINCT FROM 'provisionada' THEN
  RAISE EXCEPTION 'Provisionamento falhou';
 END IF;
 PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',executor_a,'role','magika_integracao')::text,true);
 SELECT to_jsonb(r) INTO STRICT reserva FROM public.reservar_criacao_grupo_whatsapp_integracao(a,(recibo_a->>'turma_id')::uuid,worker) r;
 IF reserva->>'status' IS DISTINCT FROM 'reserva_adquirida' THEN RAISE EXCEPTION 'Reserva positiva falhou'; END IF;
 op:=(reserva->>'operacao_id')::uuid; lease:=(reserva->>'lease_token')::uuid;
 IF public.preparar_correlacao_criacao_whatsapp_integracao(a,op,worker,lease,'7K4M9X2P8D6R3N5W','Fixture [MG-7K4M9X2P8D6R3N5W]','491760000000@s.whatsapp.net','INTEGRACAO') IS DISTINCT FROM 'preparado' THEN RAISE EXCEPTION 'Correlacao positiva falhou'; END IF;
 RESET ROLE;
 SELECT to_jsonb(o) INTO STRICT antes FROM public.operacoes_criacao_grupo_whatsapp o WHERE id=op;
 SELECT jsonb_build_object(
  'operacoes',(SELECT coalesce(jsonb_agg(to_jsonb(o) ORDER BY o.id),'[]'::jsonb) FROM public.operacoes_grupo_whatsapp o),
  'periodos',(SELECT coalesce(jsonb_agg(to_jsonb(p) ORDER BY p.id),'[]'::jsonb) FROM public.periodos_acesso p),
  'participacoes',(SELECT coalesce(jsonb_agg(to_jsonb(p) ORDER BY to_jsonb(p)::text),'[]'::jsonb) FROM public.participacoes_grupo p)
 ) INTO estado_antes;
 SELECT id INTO inclusao FROM public.operacoes_grupo_whatsapp WHERE execucao_integracao_id=a AND acao='adicionar' ORDER BY id LIMIT 1;
 SELECT id INTO remocao FROM public.operacoes_grupo_whatsapp WHERE execucao_integracao_id=a AND acao='remover' ORDER BY id LIMIT 1;
 SET LOCAL ROLE magika_integracao;
 PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',executor_b,'role','magika_integracao')::text,true);
 IF public.marcar_inicio_criacao_grupo_whatsapp_integracao(a,op,worker,lease) IS DISTINCT FROM false THEN RAISE EXCEPTION 'Lease de outro executor aceito'; END IF;
 IF public.marcar_inicio_criacao_grupo_whatsapp_integracao(b,op,worker,lease) IS DISTINCT FROM false THEN RAISE EXCEPTION 'Operacao cruzada aceita'; END IF;
 IF public.preparar_correlacao_criacao_whatsapp_integracao(a,op,worker,lease,'7K4M9X2P8D6R3N5W','Fixture [MG-7K4M9X2P8D6R3N5W]','491760000000@s.whatsapp.net','INTEGRACAO') IS DISTINCT FROM 'bloqueado' THEN RAISE EXCEPTION 'Correlacao por outro executor aceita'; END IF;
 IF public.marcar_falha_criacao_grupo_whatsapp_integracao(a,op,worker,lease,'fixture negativa') IS DISTINCT FROM false THEN RAISE EXCEPTION 'Falha por outro executor aceita'; END IF;
 IF public.marcar_falha_criacao_grupo_whatsapp_integracao(b,op,worker,lease,'fixture negativa') IS DISTINCT FROM false THEN RAISE EXCEPTION 'Falha cruzada aceita'; END IF;
 PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',executor_a,'role','magika_integracao')::text,true);
 BEGIN
  PERFORM public.verificar_execucao_integracao(b);
  RAISE EXCEPTION 'Execucao sem autorizacao aceita';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',admin_b,'role','magika_integracao')::text,true);
 FOREACH chamada IN ARRAY ARRAY['reconciliar_criacao_integracao','reconciliar_inclusao_integracao','reconciliar_remocao_integracao'] LOOP
  BEGIN
   alvo:=CASE chamada WHEN 'reconciliar_inclusao_integracao' THEN coalesce(inclusao,op)
        WHEN 'reconciliar_remocao_integracao' THEN coalesce(remocao,op) ELSE op END;
   EXECUTE format('SELECT public.%I($1,$2,$3)',chamada) USING a,alvo,gen_random_uuid();
   RAISE EXCEPTION 'Administrador nao titular aceito: %',chamada;
  EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 END LOOP;
 RESET ROLE;
 SELECT to_jsonb(o) INTO STRICT depois FROM public.operacoes_criacao_grupo_whatsapp o WHERE id=op;
 IF antes IS DISTINCT FROM depois THEN RAISE EXCEPTION 'Negativas alteraram operacao'; END IF;
 SELECT jsonb_build_object(
  'operacoes',(SELECT coalesce(jsonb_agg(to_jsonb(o) ORDER BY o.id),'[]'::jsonb) FROM public.operacoes_grupo_whatsapp o),
  'periodos',(SELECT coalesce(jsonb_agg(to_jsonb(p) ORDER BY p.id),'[]'::jsonb) FROM public.periodos_acesso p),
  'participacoes',(SELECT coalesce(jsonb_agg(to_jsonb(p) ORDER BY to_jsonb(p)::text),'[]'::jsonb) FROM public.participacoes_grupo p)
 ) INTO estado_depois;
 IF estado_antes IS DISTINCT FROM estado_depois THEN RAISE EXCEPTION 'Negativas alteraram filas, periodos ou participacoes'; END IF;
 SET LOCAL ROLE magika_integracao;
 PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',executor_a,'role','magika_integracao')::text,true);
 IF public.verificar_execucao_integracao(a) IS DISTINCT FROM true THEN RAISE EXCEPTION 'Executor legitimo bloqueado'; END IF;
 IF public.marcar_inicio_criacao_grupo_whatsapp_integracao(a,op,gen_random_uuid(),lease) IS DISTINCT FROM false THEN RAISE EXCEPTION 'Worker incorreto aceito'; END IF;
 IF public.marcar_inicio_criacao_grupo_whatsapp_integracao(a,op,worker,gen_random_uuid()) IS DISTINCT FROM false THEN RAISE EXCEPTION 'Token incorreto aceito'; END IF;
 IF public.preparar_correlacao_criacao_whatsapp_integracao(a,op,worker,lease,'7K4M9X2P8D6R3N5W','Fixture [MG-7K4M9X2P8D6R3N5W]','491760000000@s.whatsapp.net','INTEGRACAO') IS DISTINCT FROM 'preparado' THEN RAISE EXCEPTION 'Repeticao idempotente de correlacao falhou'; END IF;
 RESET ROLE;
 SELECT to_jsonb(o) INTO STRICT depois FROM public.operacoes_criacao_grupo_whatsapp o WHERE id=op;
 IF antes IS DISTINCT FROM depois THEN RAISE EXCEPTION 'Negativas de credencial ou repeticao alteraram operacao'; END IF;
 SET LOCAL ROLE magika_integracao;
 IF public.marcar_inicio_criacao_grupo_whatsapp_integracao(a,op,worker,lease) IS DISTINCT FROM true THEN RAISE EXCEPTION 'Titular legitimo bloqueado'; END IF;
 RESET ROLE;
END $teste$;
ROLLBACK;
