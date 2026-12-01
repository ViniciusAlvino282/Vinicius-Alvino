-- Proposta reversível para PostgreSQL descartável. Não é migration.
-- Isola o privilégio de anon, mantendo os acessos efetivos atuais dos consumidores.
-- Uma redução adicional dos grants de authenticated/service_role exige inventário completo.
BEGIN;
DO $$
DECLARE
 assinaturas text[] := ARRAY[
 'magika_private.antecedencia_notificacao_futura(text,integer)',
 'magika_private.auditar_preferencias_usuario()',
 'magika_private.crm_alterar_modelo_ativo(uuid,boolean)',
 'magika_private.crm_historico_modelo_mensagem(uuid,integer)',
 'magika_private.crm_previsualizar_modelo_mensagem(text,jsonb)',
 'magika_private.crm_validar_modelo_mensagem(text)',
 'magika_private.modelo_notificacao_bot_unico(text)',
 'magika_private.renderizar_notificacao_futura(text,text,text,text,text,text,timestamp with time zone)',
 'magika_private.validar_vinculo_conteudo_mvp()'
];
 assinatura text;
 oid_f oid;
 papel text;
 perdas jsonb;
 antes jsonb;
 depois jsonb;
BEGIN
 IF current_database() !~ '^magika_concorrencia_[a-f0-9]{10} IN ARRAY assinaturas LOOP
  oid_f := to_regprocedure(assinatura);
  IF oid_f IS NULL THEN RAISE EXCEPTION 'Assinatura ausente: %', assinatura; END IF;
  SELECT jsonb_object_agg(rolname,has_function_privilege(oid,oid_f,'EXECUTE')) INTO antes FROM pg_roles WHERE rolname<>'anon';
  EXECUTE format('REVOKE EXECUTE ON FUNCTION %s FROM PUBLIC, anon',oid_f::regprocedure);
  -- Apenas consumidores conhecidos; manter acesso anterior, não ampliar.
  FOREACH papel IN ARRAY ARRAY['authenticated','service_role'] LOOP
   IF coalesce((antes->>papel)::boolean,false) AND NOT has_function_privilege(papel,oid_f,'EXECUTE') THEN
    EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO %I',oid_f::regprocedure,papel);
   END IF;
  END LOOP;
  SELECT jsonb_object_agg(rolname,has_function_privilege(oid,oid_f,'EXECUTE')) INTO depois FROM pg_roles WHERE rolname<>'anon';
  -- Perdas de outros papéis precisam de revisão; não materializar grants gerais.
  SELECT coalesce(jsonb_object_agg(a.key,jsonb_build_object('antes',a.value,'depois',depois->a.key)),'{}'::jsonb)
   INTO perdas FROM jsonb_each(antes) a
   WHERE a.value IS DISTINCT FROM depois->a.key AND a.key NOT IN ('authenticated','service_role');
  IF perdas<>'{}'::jsonb THEN RAISE NOTICE 'Papéis adicionais com acesso alterado em %: %',assinatura,perdas; END IF;
  FOREACH papel IN ARRAY ARRAY['authenticated','service_role'] LOOP
   IF antes->papel IS DISTINCT FROM depois->papel THEN RAISE EXCEPTION 'ACL de consumidor mudou: % %',assinatura,papel; END IF;
  END LOOP;
  IF has_function_privilege('anon',oid_f,'EXECUTE') THEN
   RAISE EXCEPTION 'EXECUTE efetivo permanece: %', assinatura;
  END IF;
 END LOOP;
END $$;
ROLLBACK;
 THEN
  RAISE EXCEPTION 'Ensaio exige banco descartável do runner';
 END IF;
 FOREACH assinatura IN ARRAY assinaturas LOOP
  oid_f := to_regprocedure(assinatura);
  IF oid_f IS NULL THEN RAISE EXCEPTION 'Assinatura ausente: %', assinatura; END IF;
  SELECT jsonb_object_agg(rolname,has_function_privilege(oid,oid_f,'EXECUTE')) INTO antes FROM pg_roles WHERE rolname<>'anon';
  FOR papel IN SELECT rolname FROM pg_roles WHERE rolname<>'anon' AND has_function_privilege(oid,oid_f,'EXECUTE') AND NOT rolsuper LOOP
   acesso := has_function_privilege(papel,oid_f,'EXECUTE');
   IF acesso THEN
    EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO %I',oid_f::regprocedure,papel);
   END IF;
  END LOOP;
  EXECUTE format('REVOKE EXECUTE ON FUNCTION %s FROM PUBLIC, anon',oid_f::regprocedure);
  SELECT jsonb_object_agg(rolname,has_function_privilege(oid,oid_f,'EXECUTE')) INTO depois FROM pg_roles WHERE rolname<>'anon';
  IF antes IS DISTINCT FROM depois THEN RAISE EXCEPTION 'ACL de outro papel mudou: %',assinatura; END IF;
  IF has_function_privilege('anon',oid_f,'EXECUTE') THEN
   RAISE EXCEPTION 'EXECUTE efetivo permanece: %', assinatura;
  END IF;
 END LOOP;
END $$;
ROLLBACK;
