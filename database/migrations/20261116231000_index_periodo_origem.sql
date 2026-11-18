-- Indexa a FK de periodo_origem_id usada na reinsercao.
begin;

create index if not exists operacoes_grupo_whatsapp_periodo_origem_idx
  on public.operacoes_grupo_whatsapp(periodo_origem_id)
  where periodo_origem_id is not null;

commit;
