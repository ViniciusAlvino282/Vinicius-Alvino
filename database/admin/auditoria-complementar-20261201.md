# Auditoria complementar — 01/12/2026

## Segurança e Appsmith
pg_stat_activity: 11 conexões postgres com application_name Appsmith JDBC Driver. Não prova quais consultas usam a fonte. P0: migrar consultas para RPC autenticada, testar admin/operador, retirar datasource privilegiado somente após equivalência funcional.
30 tabelas public/magika_private com RLS, sem grants diretos API; nenhuma ACL explícita de coluna. Defaults public de postgres e supabase_admin concedem privilégios amplos a anon/authenticated em tabelas, funções e sequências. Proposta database/revisoes/privilegios_api_defaults.sql; não aplicada. Defaults globais PUBLIC EXECUTE e supabase_admin ainda exigem análise.

## 18 funções privadas SECURITY DEFINER
Admin: crm_alterar_modelo_ativo, crm_atualizar_bot, crm_atualizar_configuracoes_bot, crm_atualizar_configuracoes_sistema, crm_cadastrar_bot, crm_consultar_auditoria_configuracoes.
Admin/operador: crm_consultar_configuracoes_bot, crm_consultar_configuracoes_sistema, crm_consultar_meu_perfil, crm_consultar_sessoes_bot, crm_dashboard_snapshot, crm_historico_modelo_mensagem, crm_listar_bots, crm_listar_notificacoes_configuradas, crm_previsualizar_modelo_mensagem, crm_salvar_configuracao_notificacao.
Auxiliares: perfil (auth.uid e ativo), auditar_preferencias_usuario (trigger).
Todas com search_path vazio. Revisar retornos to_jsonb de linhas completas, paginação de pagamentos no dashboard, limites e validação de tipos de notificação, sessões de bot. Não foi provado vazamento. Único escritor de usuarios_perfis identificado entre funções public pesquisadas: crm_atualizar_usuario_acesso; não exclui SQL administrativo ou escritores em outros schemas.

## Migrations
Comparação textual com histórico remoto, normalizando CRLF e trim: 7 iguais (concessoes_e_reinsercao, corrige_ambiguidade_reinsercao, index_periodo_origem, fallback_duracao_primeira_concessao, reivindicacao_remocao_participacao_atual, seguranca_remocao_reconciliacao, concessoes_integradas_confirmacao_presenca). Divergentes: criacao_grupo_whatsapp_por_turma (43823 vs 43695 caracteres), concessoes_confirmacao_reconciliacao_v2 (45891 vs 44920). Não reparar histórico sem diff semântico.

## Bloqueios
Revisados caminhos de renovação, transição, confirmação de remoção, reconciliação de inclusão/remoção e recuperação de criação. Advisory aluno:grupo precede row lock nos principais caminhos; criação usa turma e depois JID. Finalização de remoção usa row lock. Trigger de pagamento e conflito exige teste de inversão de ordem com transações concorrentes; revisão não exaustiva.

## CI e dependências
Workflow testes-criacao-grupos agora inclui push da branch etapa14, workflow_dispatch e contents:read. Ubuntu/Node22; não comprova IPC Windows. Lockfile v3, 138 entradas incluindo raiz; libsignal fixado em commit Git SSH sem integrity de tarball; scripts de instalação Baileys e protobufjs. Versões diretas fixas. Não foi executado npm audit nem consultado banco CVE; não afirmar ausência de vulnerabilidades.

## Critérios de aceite
- Teste administrativo com três identidades sintéticas: 42501 após revogação, alvo inalterado, auditoria sem alteração indevida.
- Concorrência renovação/remoção: bloqueio observado, pagamento preservado, compensação única, sem deadlock ou efeitos duplicados.
- Regressão JS/SQL completa, IPC Windows e reinício real; testes opt-in não podem ser contabilizados como aprovados se skipped.
- ACL: negativas anon, positivas admin/operador conforme matriz, sem grants de coluna inesperados; validar defaults com objetos temporários em banco descartável.
- Appsmith: nenhuma conexão postgres atribuível ao app após migração e testes de todas as telas.
- Migrations: equivalência semântica e replay em banco isolado antes de reparo.
- INTEGRACAO bloqueado até evidências e aprovação.
