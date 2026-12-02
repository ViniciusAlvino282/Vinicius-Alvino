BEGIN;
DO $$ BEGIN IF current_database() !~ '^magika_concorrencia_[a-f0-9]{10}$' THEN RAISE EXCEPTION 'Banco descartavel obrigatorio'; END IF; END $$;
-- O runner de workers restaura somente catalogo; criar identidades sinteticas locais.
INSERT INTO auth.users(id,email) VALUES
 ('00000000-0000-4000-8000-000000000001','fixture-admin@example.invalid'),
 ('00000000-0000-4000-8000-000000000003','fixture-operador@example.invalid'),
 ('00000000-0000-4000-8000-000000000004','fixture-inativo@example.invalid')
ON CONFLICT(id) DO NOTHING;
INSERT INTO magika_private.usuarios_perfis(usuario_id,perfil,ativo) VALUES
 ('00000000-0000-4000-8000-000000000001','administrador',true),
 ('00000000-0000-4000-8000-000000000003','operador',true),
 ('00000000-0000-4000-8000-000000000004','operador',false)
ON CONFLICT(usuario_id) DO UPDATE SET perfil=excluded.perfil,ativo=excluded.ativo;
UPDATE public.bots SET habilitado_operacao=false WHERE habilitado_operacao;
INSERT INTO public.bots(id,nome,telefone,ativo,habilitado_operacao) VALUES ('a1500000-0000-4000-8000-000000000011','Bot consulta fixture','+5581999900911',true,true);
INSERT INTO public.configuracoes_bot(bot_id,limite_tentativas) VALUES ('a1500000-0000-4000-8000-000000000011',3) ON CONFLICT(bot_id) DO UPDATE SET limite_tentativas=3;
INSERT INTO public.alunos(id,nome) VALUES ('a1500000-0000-4000-8000-000000000012','Aluno consulta fixture');
INSERT INTO public.operacoes_grupo_whatsapp(id,aluno_id,grupo_id,acao,status,tipo_concessao,tentativas,agendada_para)
VALUES ('a1500000-0000-4000-8000-000000000013','a1500000-0000-4000-8000-000000000012','a9000000-0000-4000-8000-000000000003','remover','falha','primeira_concessao',3,now()-interval '100 years');
DO $$
DECLARE ator uuid; r jsonb; papel text;
BEGIN
 FOREACH ator IN ARRAY ARRAY['00000000-0000-4000-8000-000000000001'::uuid,'00000000-0000-4000-8000-000000000003'::uuid] LOOP
  PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',ator,'role','authenticated')::text,true);
  SET LOCAL ROLE authenticated;
  SELECT public.crm_listar_tentativas_esgotadas(100) INTO r;
  IF NOT (r->>'configuracao_disponivel')::boolean OR (r->>'limite_tentativas')::int<>3 OR NOT EXISTS(SELECT 1 FROM jsonb_array_elements(r->'operacoes') e WHERE e->>'operacao_id'='a1500000-0000-4000-8000-000000000013') THEN RAISE EXCEPTION 'Consulta nao retornou fixture'; END IF;
  BEGIN PERFORM public.crm_listar_tentativas_esgotadas(101); RAISE EXCEPTION 'Limite invalido aceito'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
  RESET ROLE;
 END LOOP;
 FOREACH ator IN ARRAY ARRAY['00000000-0000-4000-8000-000000000004'::uuid,'00000000-0000-4000-8000-000000000099'::uuid,NULL::uuid] LOOP
  PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',ator,'role','authenticated')::text,true);
  SET LOCAL ROLE authenticated;
  BEGIN PERFORM public.crm_listar_tentativas_esgotadas(100); RAISE EXCEPTION 'Identidade indevida aceita'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  RESET ROLE;
 END LOOP;
 FOREACH papel IN ARRAY ARRAY['anon','service_role'] LOOP
  EXECUTE 'SET LOCAL ROLE '||papel;
  BEGIN PERFORM public.crm_listar_tentativas_esgotadas(100); RAISE EXCEPTION 'Papel indevido aceito'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  RESET ROLE;
 END LOOP;
 IF NOT EXISTS(SELECT 1 FROM public.operacoes_grupo_whatsapp WHERE id='a1500000-0000-4000-8000-000000000013' AND tentativas=3 AND status='falha' AND worker_id IS NULL AND lease_token IS NULL) THEN RAISE EXCEPTION 'Consulta alterou operacao'; END IF;
 RAISE NOTICE 'OK consulta esgotadas: dois perfis permitidos, cinco negativas e preservacao';
END $$;
ROLLBACK;
