-- Reservas normalmente nascem sem JID. Insercoes administrativas com JID
-- devem usar o mesmo lock e a mesma verificacao das gravacoes por RPC.
create trigger proteger_jid_insercao_criacao_whatsapp before insert
  on public.operacoes_criacao_grupo_whatsapp
  for each row when (new.whatsapp_group_jid is not null)
  execute function public.proteger_correlacao_criacao_whatsapp();
