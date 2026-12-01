-- Ensaio reversível exclusivamente em banco descartável; não é migration.
BEGIN;
DO $$
DECLARE
 t text; antes jsonb; depois jsonb;
 tabelas text[] := ARRAY['alunos','grupos_whatsapp','participacoes_grupo','periodos_acesso','turmas_grupos_whatsapp','operacoes_criacao_grupo_whatsapp'];
BEGIN
 IF current_database() !~ '^magika_concorrencia_[a-f0-9]{10}$' THEN
  RAISE EXCEPTION 'Ensaio exige banco descartável do runner';
 END IF;
 FOREACH t IN ARRAY tabelas LOOP
  SELECT jsonb_object_agg(rolname||':'||priv,has_table_privilege(rolname,'public.'||t,priv))
  INTO antes FROM pg_roles CROSS JOIN unnest(ARRAY['SELECT','INSERT','UPDATE','DELETE','TRUNCATE','REFERENCES','TRIGGER']) AS p(priv)
  WHERE NOT (rolname='service_role' AND priv='TRUNCATE');
  EXECUTE format('REVOKE TRUNCATE ON TABLE public.%I FROM service_role',t);
  IF has_table_privilege('service_role','public.'||t,'TRUNCATE') THEN
   RAISE EXCEPTION 'TRUNCATE efetivo permanece: %',t;
  END IF;
  SELECT jsonb_object_agg(rolname||':'||priv,has_table_privilege(rolname,'public.'||t,priv))
  INTO depois FROM pg_roles CROSS JOIN unnest(ARRAY['SELECT','INSERT','UPDATE','DELETE','TRUNCATE','REFERENCES','TRIGGER']) AS p(priv)
  WHERE NOT (rolname='service_role' AND priv='TRUNCATE');
  IF antes IS DISTINCT FROM depois THEN RAISE EXCEPTION 'Outro privilégio efetivo mudou: %',t; END IF;
 END LOOP;
END $$;
ROLLBACK;
