-- Captura read-only do estado anterior as migrations de concessoes/grupos.
-- Executar imediatamente antes da janela de implantacao no Supabase remoto.
-- Exportar integralmente os resultados para arquivo externo versionado/seguro.
-- Este script NAO cria tabelas, NAO altera dados e NAO altera schema_migrations.

-- 1. Definicoes completas, proprietario, seguranca e ACL das funcoes substituidas.
select
  p.proname,
  pg_catalog.pg_get_function_identity_arguments(p.oid) as identity_arguments,
  pg_catalog.pg_get_userbyid(p.proowner) as owner_name,
  p.prosecdef as security_definer,
  p.proconfig as function_settings,
  p.proacl as function_acl,
  pg_catalog.pg_get_functiondef(p.oid) as function_definition
from pg_catalog.pg_proc p
join pg_catalog.pg_namespace n on n.oid = p.pronamespace
where n.nspname = 'public'
  and p.proname in (
    'ativar_matricula_apos_pagamento',
    'registrar_renovacao_acesso',
    'reivindicar_inclusao_especifica_grupo_whatsapp',
    'confirmar_inclusao_grupo_whatsapp',
    'reconciliar_operacao_grupo_whatsapp',
    'reconciliar_inclusao_grupo_whatsapp'
  )
order by p.proname, pg_catalog.pg_get_function_identity_arguments(p.oid);

-- 2. Triggers das tabelas que participam do fluxo de pagamento/concessao.
select
  n.nspname as schema_name,
  c.relname as table_name,
  t.tgname as trigger_name,
  pg_catalog.pg_get_triggerdef(t.oid, true) as trigger_definition,
  p.proname as trigger_function,
  pg_catalog.pg_get_functiondef(p.oid) as trigger_function_definition
from pg_catalog.pg_trigger t
join pg_catalog.pg_class c on c.oid = t.tgrelid
join pg_catalog.pg_namespace n on n.oid = c.relnamespace
join pg_catalog.pg_proc p on p.oid = t.tgfoid
where n.nspname = 'public'
  and c.relname in (
    'pagamentos','matriculas','operacoes_grupo_whatsapp',
    'participacoes_grupo','periodos_acesso','grupos_whatsapp',
    'turmas_grupos_whatsapp'
  )
  and not t.tgisinternal
order by c.relname, t.tgname;

-- 3. Estado RLS e ACL das tabelas envolvidas.
select
  n.nspname as schema_name,
  c.relname as table_name,
  c.relrowsecurity as rls_enabled,
  c.relforcerowsecurity as force_rls,
  c.relacl as table_acl
from pg_catalog.pg_class c
join pg_catalog.pg_namespace n on n.oid = c.relnamespace
where n.nspname = 'public'
  and c.relkind in ('r','p')
  and c.relname in (
    'pagamentos','matriculas','operacoes_grupo_whatsapp',
    'participacoes_grupo','periodos_acesso','grupos_whatsapp',
    'turmas_grupos_whatsapp'
  )
order by c.relname;

-- 4. Policies atuais.
select schemaname, tablename, policyname, permissive, roles,
       cmd, qual, with_check
from pg_catalog.pg_policies
where schemaname = 'public'
  and tablename in (
    'pagamentos','matriculas','operacoes_grupo_whatsapp',
    'participacoes_grupo','periodos_acesso','grupos_whatsapp',
    'turmas_grupos_whatsapp'
  )
order by tablename, policyname;

-- 5. Constraints e indices atuais nas tabelas que serao alteradas/consultadas.
select
  n.nspname as schema_name,
  t.relname as table_name,
  con.conname as object_name,
  pg_catalog.pg_get_constraintdef(con.oid, true) as definition
from pg_catalog.pg_constraint con
join pg_catalog.pg_class t on t.oid = con.conrelid
join pg_catalog.pg_namespace n on n.oid = t.relnamespace
where n.nspname = 'public'
  and t.relname in ('pagamentos','turmas_grupos_whatsapp')
order by t.relname, con.conname;

select schemaname, tablename, indexname, indexdef
from pg_catalog.pg_indexes
where schemaname = 'public'
  and tablename in ('pagamentos','turmas_grupos_whatsapp')
order by tablename, indexname;

-- 6. Snapshot dos vinculos turma/grupo que o backfill pode atualizar.
select to_jsonb(tg) as turmas_grupos_whatsapp_row
from public.turmas_grupos_whatsapp tg
order by tg.turma_id, tg.grupo_whatsapp_id;

-- 7. Snapshot dos campos legados usados para reconstruir os vinculos.
select id, turma_id, ativo, updated_at
from public.grupos_whatsapp
where turma_id is not null
order by id;

-- 8. Verificacao do historico: nao alterar este resultado manualmente.
select version, name
from supabase_migrations.schema_migrations
order by version;

-- 9. SOMENTE PARA CAPTURA POS-IMPLANTACAO, ANTES DE UM ROLLBACK:
-- Descomentar e exportar os resultados para preservar dados criados pelas migrations.
-- select to_jsonb(o) from public.operacoes_criacao_grupo_whatsapp o order by created_at, id;
-- select id, grupo_id, provedor, referencia_externa, status, matricula_id
-- from public.pagamentos where grupo_id is not null order by created_at, id;
