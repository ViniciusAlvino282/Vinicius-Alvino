-- Exige base candidata e proposta de isolamento. Somente laboratório.
BEGIN;
DO $
BEGIN
 IF current_database() !~ '^magika_concorrencia_[a-f0-9]{10}(id) VALUES
 ('a1510000-0000-4000-8000-000000000001'),
 ('a1510000-0000-4000-8000-000000000002'),
 ('a1510000-0000-4000-8000-000000000003'),
 ('a1510000-0000-4000-8000-000000000004');
INSERT INTO magika_private.usuarios_perfis(usuario_id,perfil,ativo) VALUES
 ('a1510000-0000-4000-8000-000000000001','administrador',true),
 ('a1510000-0000-4000-8000-000000000002','operador',true),
 ('a1510000-0000-4000-8000-000000000003','administrador',false),
 ('a1510000-0000-4000-8000-000000000004','operador',true);
INSERT INTO integracao_privada.identidades(usuario_id,papel,habilitada) VALUES
 ('a1510000-0000-4000-8000-000000000003','executor',true),
 ('a1510000-0000-4000-8000-000000000004','executor',false);
SET LOCAL ROLE authenticated;
DO $$
DECLARE
 i integer;
 usuario uuid;
 esperado text;
BEGIN
 FOR i IN 1..2 LOOP
  usuario:=('a1510000-0000-4000-8000-00000000000'||i)::uuid;
  PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',usuario,'role','authenticated')::text,true);
   esperado:=CASE WHEN i=1 THEN 'administrador' ELSE 'operador' END;
   IF public.crm_consultar_meu_perfil() IS DISTINCT FROM to_jsonb(esperado) THEN
    RAISE EXCEPTION 'Perfil legítimo bloqueado: %',i;
   END IF;
   PERFORM public.crm_dashboard_snapshot();
 END LOOP;
END $$;
RESET ROLE;
-- O indice magika_admin_unico permite somente um administrador ativo.
UPDATE magika_private.usuarios_perfis SET ativo=false WHERE usuario_id='a1510000-0000-4000-8000-000000000001';
UPDATE magika_private.usuarios_perfis SET ativo=true WHERE usuario_id='a1510000-0000-4000-8000-000000000003';
CREATE TEMP TABLE estado_isolamento_etapa15 ON COMMIT DROP AS
SELECT coalesce(jsonb_agg(to_jsonb(p) ORDER BY p.usuario_id),'[]'::jsonb) AS registros
FROM magika_private.usuarios_perfis p;
SET LOCAL ROLE authenticated;
DO $$
DECLARE i integer;
BEGIN
 FOR i IN 3..4 LOOP
  PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',('a1510000-0000-4000-8000-00000000000'||i)::uuid,'role','authenticated')::text,true);
   BEGIN
    PERFORM public.crm_consultar_meu_perfil();
    RAISE EXCEPTION 'JWT antigo de identidade técnica aceito: %',i;
   EXCEPTION WHEN insufficient_privilege THEN NULL;
   END;
   BEGIN
    PERFORM public.crm_dashboard_snapshot();
    RAISE EXCEPTION 'Dashboard acessível a identidade técnica: %',i;
   EXCEPTION WHEN insufficient_privilege THEN NULL;
   END;
 END LOOP;
END $$;
RESET ROLE;
SET LOCAL ROLE magika_integracao;
SELECT set_config('request.jwt.claims','{"sub":"a1510000-0000-4000-8000-000000000003","role":"magika_integracao"}',true);
DO $$
BEGIN
 BEGIN
  PERFORM public.crm_consultar_meu_perfil();
  RAISE EXCEPTION 'Papel técnico acessou CRM';
 EXCEPTION WHEN insufficient_privilege THEN NULL;
 END;
END $;
RESET ROLE;
DO $
BEGIN
 IF (SELECT registros FROM estado_isolamento_etapa15) IS DISTINCT FROM
    (SELECT coalesce(jsonb_agg(to_jsonb(p) ORDER BY p.usuario_id),'[]'::jsonb)
     FROM magika_private.usuarios_perfis p) THEN
  RAISE EXCEPTION 'Tentativas negadas modificaram perfis CRM';
 END IF;
END $;
ROLLBACK;
 THEN
  RAISE EXCEPTION 'Teste exige banco descartável do runner';
 END IF;
END $;
INSERT INTO auth.users(id) VALUES
 ('a1510000-0000-4000-8000-000000000001'),
 ('a1510000-0000-4000-8000-000000000002'),
 ('a1510000-0000-4000-8000-000000000003'),
 ('a1510000-0000-4000-8000-000000000004');
INSERT INTO magika_private.usuarios_perfis(usuario_id,perfil,ativo) VALUES
 ('a1510000-0000-4000-8000-000000000001','administrador',true),
 ('a1510000-0000-4000-8000-000000000002','operador',true),
 ('a1510000-0000-4000-8000-000000000003','administrador',false),
 ('a1510000-0000-4000-8000-000000000004','operador',true);
INSERT INTO integracao_privada.identidades(usuario_id,papel,habilitada) VALUES
 ('a1510000-0000-4000-8000-000000000003','executor',true),
 ('a1510000-0000-4000-8000-000000000004','executor',false);
SET LOCAL ROLE authenticated;
DO $$
DECLARE
 i integer;
 usuario uuid;
 esperado text;
BEGIN
 FOR i IN 1..2 LOOP
  usuario:=('a1510000-0000-4000-8000-00000000000'||i)::uuid;
  PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',usuario,'role','authenticated')::text,true);
   esperado:=CASE WHEN i=1 THEN 'administrador' ELSE 'operador' END;
   IF public.crm_consultar_meu_perfil() IS DISTINCT FROM to_jsonb(esperado) THEN
    RAISE EXCEPTION 'Perfil legítimo bloqueado: %',i;
   END IF;
   PERFORM public.crm_dashboard_snapshot();
 END LOOP;
END $$;
RESET ROLE;
-- O indice magika_admin_unico permite somente um administrador ativo.
UPDATE magika_private.usuarios_perfis SET ativo=false WHERE usuario_id='a1510000-0000-4000-8000-000000000001';
UPDATE magika_private.usuarios_perfis SET ativo=true WHERE usuario_id='a1510000-0000-4000-8000-000000000003';
SET LOCAL ROLE authenticated;
DO $$
DECLARE i integer;
BEGIN
 FOR i IN 3..4 LOOP
  PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',('a1510000-0000-4000-8000-00000000000'||i)::uuid,'role','authenticated')::text,true);
   BEGIN
    PERFORM public.crm_consultar_meu_perfil();
    RAISE EXCEPTION 'JWT antigo de identidade técnica aceito: %',i;
   EXCEPTION WHEN insufficient_privilege THEN NULL;
   END;
   BEGIN
    PERFORM public.crm_dashboard_snapshot();
    RAISE EXCEPTION 'Dashboard acessível a identidade técnica: %',i;
   EXCEPTION WHEN insufficient_privilege THEN NULL;
   END;
 END LOOP;
END $$;
RESET ROLE;
SET LOCAL ROLE magika_integracao;
SELECT set_config('request.jwt.claims','{"sub":"a1510000-0000-4000-8000-000000000003","role":"magika_integracao"}',true);
DO $$
BEGIN
 BEGIN
  PERFORM public.crm_consultar_meu_perfil();
  RAISE EXCEPTION 'Papel técnico acessou CRM';
 EXCEPTION WHEN insufficient_privilege THEN NULL;
 END;
END $$;
ROLLBACK;
