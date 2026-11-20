-- Renovacao e uma RPC administrativa executada exclusivamente pelo backend.
-- A tabela operacoes_grupo_whatsapp tem acesso direto restrito.
-- Executar com privilegios do proprietario postgres, sem abrir a tabela
-- aos papeis anon ou authenticated. A funcao usa search_path vazio.
begin;

alter function public.registrar_renovacao_acesso(
  uuid, uuid, uuid, text, text, text
) security definer;

revoke all on function public.registrar_renovacao_acesso(
  uuid, uuid, uuid, text, text, text
) from public, anon, authenticated;

grant execute on function public.registrar_renovacao_acesso(
  uuid, uuid, uuid, text, text, text
) to service_role;

commit;
