-- Proposta local; não executar em produção sem regressão dos wrappers.
begin;
revoke execute on function magika_private.crm_alterar_modelo_ativo(uuid,boolean),
 magika_private.crm_previsualizar_modelo_mensagem(text,jsonb),
 magika_private.crm_historico_modelo_mensagem(uuid,integer),
 magika_private.auditar_preferencias_usuario() from public, anon;
-- Preservar chamadas autenticadas dos wrappers existentes.
grant execute on function magika_private.crm_alterar_modelo_ativo(uuid,boolean),
 magika_private.crm_previsualizar_modelo_mensagem(text,jsonb),
 magika_private.crm_historico_modelo_mensagem(uuid,integer) to authenticated;
-- Defaults do proprietário postgres; não alterar supabase_admin sem validar plataforma.
alter default privileges for role postgres in schema public revoke all on tables from anon, authenticated;
alter default privileges for role postgres in schema public revoke all on sequences from anon, authenticated;
alter default privileges for role postgres in schema public revoke execute on functions from anon, authenticated;
-- PUBLIC EXECUTE global exige decisão separada (afeta outros schemas).
commit;
