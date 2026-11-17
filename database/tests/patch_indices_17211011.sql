-- Snapshot de testes: índices observados no schema remoto após a migration
-- 20261117211011 (indices_para_fks_sem_cobertura).
-- Este arquivo NÃO é a migration original e NÃO deve ser aplicado em produção.
-- As definições foram reconstruídas de pg_get_indexdef no banco remoto.
-- Executar somente depois de schema_base_supabase.sql, em PostgreSQL local isolado.

create index if not exists idx_grupos_whatsapp_turma_id
  on public.grupos_whatsapp using btree (turma_id);

create index if not exists idx_matriculas_curso_id
  on public.matriculas using btree (curso_id);

create index if not exists idx_matriculas_produto_id
  on public.matriculas using btree (produto_id);

create index if not exists idx_notificacoes_grupo_id
  on public.notificacoes using btree (grupo_id);

create index if not exists idx_operacoes_grupo_whatsapp_grupo_id
  on public.operacoes_grupo_whatsapp using btree (grupo_id);

create index if not exists idx_operacoes_grupo_whatsapp_matricula_id
  on public.operacoes_grupo_whatsapp using btree (matricula_id);

create index if not exists idx_pagamentos_matricula_id
  on public.pagamentos using btree (matricula_id);

create index if not exists idx_pagamentos_produto_id
  on public.pagamentos using btree (produto_id);

create index if not exists idx_participacoes_grupo_grupo_id
  on public.participacoes_grupo using btree (grupo_id);

create index if not exists idx_periodos_acesso_matricula_id
  on public.periodos_acesso using btree (matricula_id);

create index if not exists idx_periodos_acesso_renovado_de
  on public.periodos_acesso using btree (renovado_de);

create index if not exists idx_produtos_turma_id
  on public.produtos using btree (turma_id);
