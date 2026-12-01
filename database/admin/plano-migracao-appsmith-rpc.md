# Migração Appsmith para RPC autenticada
Inventário do catálogo remoto: 35 assinaturas crm_ acessíveis a authenticated (34 nomes).
Não foi possível inventariar os arquivos de consultas do Appsmith: buscas no master sem resultados, branches codex/migracao-master-rpc e fix/cursos-carregamento-rota-20261129 sem delta em relação a master. Não remover datasource sem inventário real.
## Contratos disponíveis
Dashboard: crm_dashboard_snapshot, crm_dashboard_relatorios.
Cursos: crm_cursos_listar_mvp, crm_curso_conteudo_mvp, crm_curso_salvar_mvp, crm_curso_item_salvar_mvp, crm_curso_item_atualizar_mvp, crm_curso_publicacao_mvp.
Configurações: crm_consultar_configuracoes_sistema, crm_atualizar_configuracoes_sistema, crm_atualizar_parametros_gerais.
Bots: crm_listar_bots, crm_consultar_sessoes_bot, crm_consultar_configuracoes_bot, crm_atualizar_configuracoes_bot, crm_cadastrar_bot, crm_atualizar_bot, crm_solicitar_reinicio_bot, crm_decidir_reinicio_bot, crm_listar_solicitacoes_reinicio_bot.
Notificações: crm_listar_notificacoes_configuradas, crm_salvar_configuracao_notificacao, crm_alterar_modelo_ativo, crm_previsualizar_modelo_mensagem, crm_historico_modelo_mensagem.
Segurança: crm_consultar_meu_perfil, crm_consultar_minhas_sessoes, crm_listar_usuarios_acesso, crm_atualizar_usuario_acesso, crm_consultar_auditoria_acessos, crm_consultar_auditoria_configuracoes, crm_consultar_preferencias_pessoais, crm_salvar_preferencias_pessoais.
## Transição
Usar POST /rest/v1/rpc/<nome> com apikey publishable e Authorization Bearer do usuário autenticado; nunca postgres/service_role no cliente. Inventariar dependências por tela e testar perfis, expiração, logout, negativas 42501. Remover datasource JDBC apenas após paridade e verificar pg_stat_activity.
## Novas propostas
crm_pagamentos_pagina: 50 padrão, máximo 200, offset limitado, ordenação determinística; snapshot ainda não limitado até migração do frontend. Offset pode deslocar registros durante inserções concorrentes.
crm_indicadores_comerciais: pagamentos aprovados BRL com pago_em no mês local, meta padrão 50000, ticket médio e percentual. Não equivale a lucro ou faturamento líquido; sem fallback de data, diferente do relatório legado. Validar regra comercial e pagamentos sem pago_em. Nenhuma proposta aplicada.
## UX
Preservar tema claro e preferências pessoais, verificar controle de tema em viewport móvel, navegação e proteção de formulário sujo antes de alterar widgets. Código do widget não recuperado; sem implementação visual nesta rodada.
