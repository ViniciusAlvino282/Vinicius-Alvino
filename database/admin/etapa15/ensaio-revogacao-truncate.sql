-- PROPOSTA para ensaio descartável. Não é migration. Não executar no remoto.
-- Exige transação e rollback; não modifica privilégios de SELECT/DML.
BEGIN;
REVOKE TRUNCATE ON public.alunos, public.grupos_whatsapp,
 public.participacoes_grupo, public.periodos_acesso,
 public.turmas_grupos_whatsapp, public.operacoes_criacao_grupo_whatsapp
 FROM service_role;
DO $$
DECLARE t text;
BEGIN
 FOREACH t IN ARRAY ARRAY['alunos','grupos_whatsapp','participacoes_grupo','periodos_acesso','turmas_grupos_whatsapp','operacoes_criacao_grupo_whatsapp']
 LOOP
  IF has_table_privilege('service_role','public.'||t,'TRUNCATE') THEN
   RAISE EXCEPTION 'TRUNCATE efetivo permanece: %', t;
  END IF;
 END LOOP;
END $$;
ROLLBACK;
