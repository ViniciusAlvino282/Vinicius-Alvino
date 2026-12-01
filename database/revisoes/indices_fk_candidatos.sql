-- Proposta para banco descartável; avaliar EXPLAIN e custo de escrita antes de produção.
-- Não aplicar automaticamente. Conferir índices equivalentes e nomes existentes.
begin;
create index if not exists "idx_fk_auditoria_acessos_administrador_id" on "magika_private"."auditoria_acessos" ("administrador_id");
create index if not exists "idx_fk_auditoria_acessos_usuario_alvo_id" on "magika_private"."auditoria_acessos" ("usuario_alvo_id");
create index if not exists "idx_fk_auditoria_preferencias_usuario_usuario_id" on "magika_private"."auditoria_preferencias_usuario" ("usuario_id");
create index if not exists "idx_fk_solicitacoes_reinicio_bot_bot_id" on "magika_private"."solicitacoes_reinicio_bot" ("bot_id");
create index if not exists "idx_fk_solicitacoes_reinicio_bot_decidido_por" on "magika_private"."solicitacoes_reinicio_bot" ("decidido_por");
create index if not exists "idx_fk_solicitacoes_reinicio_bot_solicitante_id" on "magika_private"."solicitacoes_reinicio_bot" ("solicitante_id");
create index if not exists "idx_fk_curso_materiais_aula_id" on "public"."curso_materiais" ("aula_id");
create index if not exists "idx_fk_cursos_categoria_id" on "public"."cursos" ("categoria_id");
create index if not exists "idx_fk_notificacoes_periodo_acesso_id" on "public"."notificacoes" ("periodo_acesso_id");
create index if not exists "idx_fk_operacoes_criacao_grupo_whatsapp_grupo_whatsapp_id" on "public"."operacoes_criacao_grupo_whatsapp" ("grupo_whatsapp_id");
create index if not exists "idx_fk_operacoes_criacao_grupo_whatsapp_primeira_matricula_id" on "public"."operacoes_criacao_grupo_whatsapp" ("primeira_matricula_id");
create index if not exists "idx_fk_operacoes_criacao_grupo_whatsapp_primeiro_aluno_id" on "public"."operacoes_criacao_grupo_whatsapp" ("primeiro_aluno_id");
create index if not exists "idx_fk_operacoes_criacao_grupo_whatsapp_primeiro_pagamento_id" on "public"."operacoes_criacao_grupo_whatsapp" ("primeiro_pagamento_id");
create index if not exists "idx_fk_operacoes_grupo_whatsapp_periodo_base_id" on "public"."operacoes_grupo_whatsapp" ("periodo_base_id");
create index if not exists "idx_fk_operacoes_grupo_whatsapp_periodo_origem_id" on "public"."operacoes_grupo_whatsapp" ("periodo_origem_id");
create index if not exists "idx_fk_pagamentos_grupo_id" on "public"."pagamentos" ("grupo_id");
create index if not exists "idx_fk_periodos_acesso_pagamento_id" on "public"."periodos_acesso" ("pagamento_id");
create index if not exists "idx_fk_turma_encontros_aula_id" on "public"."turma_encontros" ("aula_id");
commit;
