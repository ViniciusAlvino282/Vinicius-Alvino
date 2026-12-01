-- Ensaio reversível exclusivamente em banco descartável; não é migration.
BEGIN;
DO $$
DECLARE
 t text; antes jsonb; depois jsonb;
 -- Inventario efetivo remoto de 01/12/2026: 18 tabelas public.
 tabelas text[] := ARRAY['alunos','curso_aulas','curso_categorias','curso_materiais','curso_midias','curso_modulos','cursos','grupos_whatsapp','matriculas','notificacoes','operacoes_criacao_grupo_whatsapp','pagamentos','participacoes_grupo','periodos_acesso','produtos','turma_encontros','turmas','turmas_grupos_whatsapp'];
BEGIN
 IF current_database() !~ '^magika_concorrencia_[a-f0-9]{10}$' THEN
  RAISE EXCEPTION 'Ensaio exige banco descartável do runner';
 END IF;
 IF cardinality(tabelas) <> 18 OR (SELECT count(DISTINCT x) FROM unnest(tabelas) AS u(x)) <> 18 THEN
  RAISE EXCEPTION 'Inventario esperado: 18 tabelas distintas';
 END IF;
 FOREACH t IN ARRAY tabelas LOOP
  IF NOT has_table_privilege('service_role','public.'||t,'TRUNCATE') THEN
   RAISE EXCEPTION 'Catalogo descartavel diverge do inventario remoto: %',t;
  END IF;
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
 RAISE NOTICE 'Ensaio TRUNCATE: 18/18 tabelas verificadas; rollback a seguir';
END $$;
ROLLBACK;
