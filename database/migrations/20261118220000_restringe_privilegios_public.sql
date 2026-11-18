-- Restringe os privilégios de acesso direto no schema public.
-- Migration aditiva: aplicar somente após revisão e homologação.
-- Esta migration não foi executada no Supabase remoto.

begin;

-- Revoga concessões explícitas e de PUBLIC nas tabelas e views existentes.
-- Mantém os privilégios próprios de service_role e dos proprietários.
revoke all privileges on all tables in schema public from public, anon, authenticated;

-- Remove concessões explícitas e de PUBLIC sobre sequências existentes.
revoke all privileges on all sequences in schema public from public, anon, authenticated;

-- RPCs do schema public são acessadas pelo backend autorizado.
-- service_role mantém suas concessões explícitas.
revoke execute on all functions in schema public from public, anon, authenticated;

-- Corrige os privilégios padrão do papel postgres.
alter default privileges for role postgres in schema public
  revoke all privileges on tables from public, anon, authenticated;
alter default privileges for role postgres in schema public
  revoke all privileges on sequences from public, anon, authenticated;
alter default privileges for role postgres in schema public
  revoke execute on functions from public, anon, authenticated;

-- supabase_admin é proprietário de objetos no projeto remoto, mas não existe
-- no snapshot local. A alteração é aplicada somente quando o papel existir.
do $$
begin
  if exists (select 1 from pg_roles where rolname = 'supabase_admin') then
    execute 'alter default privileges for role supabase_admin in schema public revoke all privileges on tables from public, anon, authenticated';
    execute 'alter default privileges for role supabase_admin in schema public revoke all privileges on sequences from public, anon, authenticated';
    execute 'alter default privileges for role supabase_admin in schema public revoke execute on functions from public, anon, authenticated';
  end if;
end;
$$;

-- A migration 20261117220000 substitui esta função. Reafirma sua ACL
-- explicitamente, sem depender das permissões da definição anterior.
revoke all privileges on function public.ativar_matricula_apos_pagamento()
  from public, anon, authenticated;
grant execute on function public.ativar_matricula_apos_pagamento()
  to service_role;

commit;
