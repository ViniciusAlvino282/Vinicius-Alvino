-- Exige base candidata e proposta de isolamento. Somente laboratório.
BEGIN;
INSERT INTO auth.users(id) VALUES
 ('a1510000-0000-4000-8000-000000000001'),
 ('a1510000-0000-4000-8000-000000000002'),
 ('a1510000-0000-4000-8000-000000000003'),
 ('a1510000-0000-4000-8000-000000000004');
INSERT INTO magika_private.usuarios_perfis(usuario_id,perfil,ativo) VALUES
 ('a1510000-0000-4000-8000-000000000001','administrador',true),
 ('a1510000-0000-4000-8000-000000000002','operador',true),
 ('a1510000-0000-4000-8000-000000000003','administrador',true),
 ('a1510000-0000-4000-8000-000000000004','operador',true);
INSERT INTO integracao_privada.identidades(usuario_id,papel,habilitada) VALUES
 ('a1510000-0000-4000-8000-000000000003','executor',true),
 ('a1510000-0000-4000-8000-000000000004','executor',false);
SET LOCAL ROLE authenticated;
DO $$
DECLARE i integer;
DECLARE usuario uuid;
DECLARE esperado text;
BEGIN
 FOR i IN 1..4 LOOP
  usuario:=('a1510000-0000-4000-8000-00000000000'||i)::uuid;
  PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',usuario,'role','authenticated')::text,true);
  IF i<=2 THEN
   esperado:=CASE WHEN i=1 THEN 'administrador' ELSE 'operador' END;
   IF public.crm_consultar_meu_perfil() IS DISTINCT FROM to_jsonb(esperado) THEN
    RAISE EXCEPTION 'Perfil legítimo bloqueado: %',i;
   END IF;
   PERFORM public.crm_dashboard_snapshot();
  ELSE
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
  END IF;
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
