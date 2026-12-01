-- CANDIDATA: exclusivamente laboratorio; nao executar em producao.
BEGIN;
DO $$ BEGIN
 IF current_database() !~ '^magika_concorrencia_[a-f0-9]{10}$' OR current_user <> 'postgres' THEN RAISE EXCEPTION 'Somente laboratorio descartavel'; END IF;
END $$;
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
  IF NOT has_table_privilege('service_role','public.'||t,'DELETE') THEN
   RAISE EXCEPTION 'Catalogo descartavel diverge do inventario remoto: %',t;
  END IF;
  SELECT jsonb_object_agg(rolname||':'||priv,has_table_privilege(rolname,'public.'||t,priv))
  INTO antes FROM pg_roles CROSS JOIN unnest(ARRAY['SELECT','INSERT','UPDATE','DELETE','TRUNCATE','REFERENCES','TRIGGER']) AS p(priv)
  WHERE NOT (rolname='service_role' AND priv='DELETE');
  EXECUTE format('REVOKE DELETE ON TABLE public.%I FROM service_role',t);
  IF has_table_privilege('service_role','public.'||t,'DELETE') THEN
   RAISE EXCEPTION 'DELETE efetivo permanece: %',t;
  END IF;
  SELECT jsonb_object_agg(rolname||':'||priv,has_table_privilege(rolname,'public.'||t,priv))
  INTO depois FROM pg_roles CROSS JOIN unnest(ARRAY['SELECT','INSERT','UPDATE','DELETE','TRUNCATE','REFERENCES','TRIGGER']) AS p(priv)
  WHERE NOT (rolname='service_role' AND priv='DELETE');
  IF antes IS DISTINCT FROM depois THEN RAISE EXCEPTION 'Outro privilégio efetivo mudou: %',t; END IF;
 END LOOP;
 RAISE NOTICE 'Ensaio DELETE: 18/18 tabelas verificadas; rollback a seguir';
END $$;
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
 IF current_database() !~ '^magika_concorrencia_[a-f0-9]{10}$' THEN
  RAISE EXCEPTION 'Ensaio exige banco descartável do runner';
 END IF;
 FOREACH assinatura IN ARRAY assinaturas LOOP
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
  -- Funcao de trigger: nao e RPC; nao preservar EXECUTE direto do authenticated.
  IF assinatura='magika_private.auditar_preferencias_usuario()' THEN
   EXECUTE format('REVOKE EXECUTE ON FUNCTION %s FROM authenticated',oid_f::regprocedure);
   IF has_function_privilege('authenticated',oid_f,'EXECUTE') THEN
    RAISE EXCEPTION 'EXECUTE direto do trigger permanece';
   END IF;
   antes := jsonb_set(antes,'{authenticated}','false'::jsonb);
  END IF;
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
CREATE ROLE magika_executor_notificacoes NOLOGIN NOINHERIT NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS;
GRANT USAGE ON SCHEMA public,magika_private TO magika_executor_notificacoes;
GRANT EXECUTE ON FUNCTION public.processar_acessos_vencidos(),magika_private.antecedencia_notificacao_futura(text,integer),magika_private.modelo_notificacao_bot_unico(text),magika_private.renderizar_notificacao_futura(text,text,text,text,text,text,timestamptz),magika_private.crm_validar_modelo_mensagem(text) TO magika_executor_notificacoes;
GRANT SELECT (id,nome) ON public.alunos TO magika_executor_notificacoes;
CREATE POLICY etapa15_executor_leitura ON public.alunos FOR SELECT TO magika_executor_notificacoes USING (true);
GRANT SELECT (id,nome) ON public.cursos TO magika_executor_notificacoes;
CREATE POLICY etapa15_executor_leitura ON public.cursos FOR SELECT TO magika_executor_notificacoes USING (true);
GRANT SELECT (id,curso_id) ON public.matriculas TO magika_executor_notificacoes;
CREATE POLICY etapa15_executor_leitura ON public.matriculas FOR SELECT TO magika_executor_notificacoes USING (true);
GRANT SELECT (id,nome,curso_id) ON public.turmas TO magika_executor_notificacoes;
CREATE POLICY etapa15_executor_leitura ON public.turmas FOR SELECT TO magika_executor_notificacoes USING (true);
GRANT SELECT (id,nome,turma_id) ON public.grupos_whatsapp TO magika_executor_notificacoes;
CREATE POLICY etapa15_executor_leitura ON public.grupos_whatsapp FOR SELECT TO magika_executor_notificacoes USING (true);
GRANT SELECT (id,ativo,habilitado_operacao) ON public.bots TO magika_executor_notificacoes;
CREATE POLICY etapa15_executor_leitura ON public.bots FOR SELECT TO magika_executor_notificacoes USING (true);
GRANT SELECT (bot_id,tipo_notificacao,mensagem,antecedencia_dias,ativo) ON public.configuracoes_notificacoes TO magika_executor_notificacoes;
CREATE POLICY etapa15_executor_leitura ON public.configuracoes_notificacoes FOR SELECT TO magika_executor_notificacoes USING (true);
GRANT SELECT (id,aluno_id,grupo_id,matricula_id,status,termina_em) ON public.periodos_acesso TO magika_executor_notificacoes;
CREATE POLICY etapa15_executor_leitura ON public.periodos_acesso FOR SELECT TO magika_executor_notificacoes USING (true);
GRANT SELECT (id,aluno_id,grupo_id,status) ON public.participacoes_grupo TO magika_executor_notificacoes;
CREATE POLICY etapa15_executor_leitura ON public.participacoes_grupo FOR SELECT TO magika_executor_notificacoes USING (true);
GRANT SELECT (chave_evento) ON public.notificacoes TO magika_executor_notificacoes;
CREATE POLICY etapa15_executor_leitura ON public.notificacoes FOR SELECT TO magika_executor_notificacoes USING (true);
GRANT SELECT (aluno_id,grupo_id,acao,status) ON public.operacoes_grupo_whatsapp TO magika_executor_notificacoes;
CREATE POLICY etapa15_executor_leitura ON public.operacoes_grupo_whatsapp FOR SELECT TO magika_executor_notificacoes USING (true);
GRANT UPDATE (status) ON public.periodos_acesso TO magika_executor_notificacoes;
CREATE POLICY etapa15_executor_atualizacao ON public.periodos_acesso FOR UPDATE TO magika_executor_notificacoes USING (status='ativo' AND termina_em<=now()) WITH CHECK (status='vencido');
GRANT UPDATE (status) ON public.participacoes_grupo TO magika_executor_notificacoes;
CREATE POLICY etapa15_executor_atualizacao ON public.participacoes_grupo FOR UPDATE TO magika_executor_notificacoes USING (status='membro') WITH CHECK (status='remocao_pendente');
GRANT INSERT (aluno_id,grupo_id,periodo_acesso_id,tipo,canal,status,chave_evento,mensagem,dados,agendada_para) ON public.notificacoes TO magika_executor_notificacoes;
CREATE POLICY etapa15_executor_insercao ON public.notificacoes FOR INSERT TO magika_executor_notificacoes WITH CHECK (canal='whatsapp' AND status='pendente' AND tipo IN ('acesso_proximo_vencimento','acesso_vencido','remocao_pendente'));
GRANT INSERT (pagamento_id,matricula_id,aluno_id,grupo_id,acao,status,agendada_para) ON public.operacoes_grupo_whatsapp TO magika_executor_notificacoes;
CREATE POLICY etapa15_executor_insercao ON public.operacoes_grupo_whatsapp FOR INSERT TO magika_executor_notificacoes WITH CHECK (acao='remover' AND status='pendente' AND pagamento_id IS NULL AND matricula_id IS NULL);
GRANT CREATE ON SCHEMA public TO magika_executor_notificacoes;
ALTER FUNCTION public.gerar_notificacoes_automaticas() OWNER TO magika_executor_notificacoes;
REVOKE CREATE ON SCHEMA public FROM magika_executor_notificacoes;
ALTER FUNCTION public.gerar_notificacoes_automaticas() SECURITY DEFINER;

COMMIT;
