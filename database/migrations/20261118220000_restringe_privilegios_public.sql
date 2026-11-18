-- Restringe os privilégios de acesso direto no schema public.
-- Esta migration é aditiva e deve ser aplicada somente após revisão e homologação.
-- Não altera o Supabase remoto enquanto não for executada via pipeline autorizado.

begin;

-- Remove concessões diretas atualmente observadas em tabelas e views.
-- service_role e os proprietários dos objetos não são afetados.
revoke all privileges on all tables in schema public from anon, authenticated;

-- Remove concessões diretas sobre sequências existentes.
revoke all privileges on all sequences in schema public from anon, authenticated;

-- As funções operacionais devem ser chamadas pelo backend autorizado.
-- Não revoga os privilégios explícitos já concedidos a service_role.
revoke execute on all functions in schema public from public, anon, authenticated;

-- Corrige os privilégios padrão para objetos criados por ambos os papéis
-- que aparecem no catálogo remoto como criadores de objetos do schema public.
alter default privileges for role postgres in schema public
  revoke all privileges on tables from anon, authenticated;
alter default privileges for role postgres in schema public
  revoke all privileges on sequences from anon, authenticated;
alter default privileges for role postgres in schema public
  revoke execute on functions from public, anon, authenticated;

alter default privileges for role supabase_admin in schema public
  revoke all privileges on tables from anon, authenticated;
alter default privileges for role supabase_admin in schema public
  revoke all privileges on sequences from anon, authenticated;
alter default privileges for role supabase_admin in schema public
  revoke execute on functions from public, anon, authenticated;

-- A função é substituída nas migrations anteriores e precisa terminar
-- com ACL explícita, sem depender da ACL que existia antes do CREATE OR REPLACE.
revoke all privileges on function public.ativar_matricula_apos_pagamento()
  from public, anon, authenticated;
grant execute on function public.ativar_matricula_apos_pagamento()
  to service_role;

commit;
