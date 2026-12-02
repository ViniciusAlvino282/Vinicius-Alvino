BEGIN;
DO $$ BEGIN IF current_database() !~ '^magika_concorrencia_[a-f0-9]{10}$' THEN RAISE EXCEPTION 'Somente laboratorio'; END IF; END $$;
DO $$
DECLARE b uuid:=gen_random_uuid(); s uuid:=gen_random_uuid(); w uuid:=gen_random_uuid(); u uuid:=gen_random_uuid(); outro uuid:=gen_random_uuid(); caso text; teto integer;
BEGIN
 UPDATE public.bots SET habilitado_operacao=false WHERE habilitado_operacao;
 INSERT INTO auth.users(id,email) VALUES(u,'worker-fixture@example.invalid'),(outro,'outro-fixture@example.invalid');
 INSERT INTO public.bots(id,nome,telefone,ativo,habilitado_operacao) VALUES(b,'Fixture identidade','+5581999900981',true,true);
 INSERT INTO public.configuracoes_bot(bot_id,limite_tentativas) VALUES(b,3) ON CONFLICT(bot_id) DO UPDATE SET limite_tentativas=3;
 INSERT INTO public.sessoes_bot(id,bot_id,estado,conectado_em) VALUES(s,b,'conectado',now());
 INSERT INTO magika_private.vinculos_workers_operacionais(worker_id,sessao_id,usuario_id,finalidade,valido_ate) VALUES(w,s,u,'inclusao',now()+interval '1 hour');
 PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',u,'role','authenticated')::text,true);
 teto:=magika_private.validar_vinculo_worker_operacional(w,b,s,'inclusao');
 IF teto IS DISTINCT FROM 3 THEN RAISE EXCEPTION 'Vinculo valido rejeitado'; END IF;
 FOREACH caso IN ARRAY ARRAY['worker','bot','sessao','finalidade','usuario','sem_usuario','revogado','expirado','desconectado','bot_desabilitado'] LOOP
  BEGIN
   IF caso='usuario' THEN PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',outro)::text,true); END IF;
   IF caso='sem_usuario' THEN PERFORM set_config('request.jwt.claims','{}',true); END IF;
   IF caso='revogado' THEN UPDATE magika_private.vinculos_workers_operacionais SET revogado_em=now() WHERE worker_id=w; END IF;
   IF caso='expirado' THEN UPDATE magika_private.vinculos_workers_operacionais SET valido_ate=now()-interval '1 second' WHERE worker_id=w; END IF;
   IF caso='desconectado' THEN UPDATE public.sessoes_bot SET estado='desconectado' WHERE id=s; END IF;
   IF caso='bot_desabilitado' THEN UPDATE public.bots SET habilitado_operacao=false WHERE id=b; END IF;
   PERFORM magika_private.validar_vinculo_worker_operacional(CASE WHEN caso='worker' THEN outro ELSE w END,CASE WHEN caso='bot' THEN outro ELSE b END,CASE WHEN caso='sessao' THEN outro ELSE s END,CASE WHEN caso='finalidade' THEN 'remocao' ELSE 'inclusao' END);
   RAISE EXCEPTION 'Identidade indevida aceita: %',caso;
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
 END LOOP;
 IF magika_private.validar_vinculo_worker_operacional(w,b,s,'inclusao') IS DISTINCT FROM 3 THEN RAISE EXCEPTION 'Estado valido nao preservado'; END IF;
 UPDATE public.configuracoes_bot SET limite_tentativas=1 WHERE bot_id=b;
 IF magika_private.validar_vinculo_worker_operacional(w,b,s,'inclusao') IS DISTINCT FROM 1 THEN RAISE EXCEPTION 'Configuracao nova nao observada'; END IF;
 IF EXISTS(SELECT 1 FROM unnest(ARRAY['anon','authenticated','service_role']) p WHERE has_function_privilege(p,'magika_private.validar_vinculo_worker_operacional(uuid,uuid,uuid,text)','EXECUTE') OR has_table_privilege(p,'magika_private.vinculos_workers_operacionais','SELECT,INSERT,UPDATE,DELETE')) THEN RAISE EXCEPTION 'Privilegio direto indevido'; END IF;
 RAISE NOTICE 'OK identidade: vinculo valido, dez negativas, novo limite e ACL';
END $$;
ROLLBACK;
