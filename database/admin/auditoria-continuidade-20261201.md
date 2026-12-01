# Auditoria de continuidade — 01/12/2026

## Inventário de migrations
Comparação main...codex/continuidade-etapa14, somente arquivos retornados pelo compare; não é inventário integral do repositório. Supabase remoto: 58 registros. Correspondência por nome não comprova equivalência SQL. Não alterar histórico automaticamente.

| Versão branch | Nome | Versão remota por nome |
|---|---|---|
| 20261116210000 | concessoes_e_reinsercao | 20261117014641 |
| 20261116230000 | corrige_ambiguidade_reinsercao | 20261117014742 |
| 20261116231000 | index_periodo_origem | 20261117014811 |
| 20261116233000 | fallback_duracao_primeira_concessao | 20261117015017 |
| 20261116234500 | reivindicacao_remocao_participacao_atual | 20261117015053 |
| 20261117200000 | seguranca_remocao_reconciliacao | 20261117014646 |
| 20261117220000 | criacao_grupo_whatsapp_por_turma | 20261119224344 |
| 20261117235959 | concessoes_confirmacao_reconciliacao_v2 | 20261119224350 |
| 20261118210000 | concessoes_integradas_confirmacao_presenca | 20261117014652 |
| 20261120120000 | idempotencia_inicio_criacao_grupo | Sem correspondência nominal |
| 20261120121000 | criacao_grupo_multiplos_participantes | Sem correspondência nominal |
| 20261126120000 | restringe_renovacao_grupo_contratado | Sem correspondência nominal |
| 20261126121000 | restringe_exposicao_lease_criacao_grupo | Sem correspondência nominal |
| 20261126122000 | encadeia_periodos_renovacao | Sem correspondência nominal |
| 20261126123000 | consolida_regras_renovacao | Sem correspondência nominal |
| 20261126124000 | unifica_elegibilidade_operacional | Sem correspondência nominal |
| 20261126125000 | autoriza_mutacoes_e_compensacao | Sem correspondência nominal |
| 20261126126000 | correlacao_hibrida_criacao | Sem correspondência nominal |
| 20261126127000 | protege_jid_insercao_criacao | Sem correspondência nominal |
| 20261126128000 | restringe_reinsercao_vigencia_efetiva | Sem correspondência nominal |
| 20261126129000 | isola_integracao_autorizacao_por_execucao | Sem correspondência nominal |
| 20261127051203 | identifica_escopo_fixtures_integracao | Sem correspondência nominal |
| 20261127052414 | aplica_escopo_triggers_pagamento | Sem correspondência nominal |
| 20261127052632 | protege_consumidores_notificacoes_operacionais | Sem correspondência nominal |
| 20261127053107 | restringe_reivindicacao_remocao_por_execucao | Sem correspondência nominal |
| 20261127053349 | protege_reivindicacoes_inclusao_operacionais | Sem correspondência nominal |
| 20261127054234 | isola_reservas_criacao_por_execucao | Sem correspondência nominal |
| 20261127054515 | isola_reivindicacao_inclusao_autenticada | Sem correspondência nominal |
| 20261127055309 | protege_marcadores_e_transicoes_integracao | Sem correspondência nominal |
| 20261127055544 | confirma_remocao_por_escopo_e_identidade | Sem correspondência nominal |
| 20261127060500 | isola_registro_jid_criacao | Sem correspondência nominal |
| 20261127060635 | confirma_criacao_individual_por_escopo | Sem correspondência nominal |
| 20261127060808 | confirma_inclusao_e_criacao_multipla_por_escopo | Sem correspondência nominal |
| 20261127061031 | isola_finalizacoes_whatsapp | Sem correspondência nominal |
| 20261127061152 | restringe_recuperacao_e_reconciliacao_operacionais | Sem correspondência nominal |
| 20261127061312 | integra_compensacao_e_notificacoes | Sem correspondência nominal |
| 20261127062053 | prova_privada_recuperacao_criacao | Sem correspondência nominal |
| 20261127063143 | delega_autoridade_simulacao_whatsapp | Sem correspondência nominal |
| 20261127231200 | reconcilia_remocao_simulada | Sem correspondência nominal |
| 20261127234500 | reconcilia_inclusao_simulada | Sem correspondência nominal |
| 20261127234600 | reconcilia_criacao_simulada | Sem correspondência nominal |
| 20261127234700 | verifica_identidade_pn_lid_simulada | Sem correspondência nominal |
| 20261128002200 | autoriza_identidade_transporte_simulado | Sem correspondência nominal |
| 20261128010000 | vincula_identidade_a_reconciliacao | Sem correspondência nominal |
| 20261128010500 | ciclo_fixtures_integracao | Sem correspondência nominal |

### Remotas sem correspondência nominal no delta
- 20261114012439 create_initial_course_management_schema
- 20261114015223 create_operational_management_views
- 20261114204654 whatsapp_group_authorization_structure
- 20261115000058 whatsapp_group_queue_leases_and_confirmation
- 20261115000216 harden_whatsapp_queue_claim_and_timezone
- 20261115000243 fix_ambiguous_lease_expiry_reference
- 20261115000617 add_whatsapp_operation_reconciliation
- 20261115001107 revalidate_group_before_confirming_membership
- 20261115002809 add_group_removal_queue_and_reconciliation
- 20261115011838 add_specific_group_removal_claim
- 20261115012852 add_specific_group_inclusion_claim
- 20261115020837 preserve_group_departure_timestamp_on_reinclusion
- 20261115031017 preserve_inclusion_reconciliation_history
- 20261115031301 preserve_group_operation_finalization_history
- 20261115031453 preserve_group_inclusion_confirmation_history
- 20261115031543 preserve_group_removal_operation_history
- 20261115031631 preserve_group_removal_reconciliation_history
- 20261115031758 revoke_direct_group_operation_table_access
- 20261115031932 restrict_service_role_group_operations_table_access
- 20261115033321 unificar_fluxo_pagamento_periodo_participacao_operacao
- 20261116203210 fix_group_access_reinsertion_and_removal_lease
- 20261117211011 indices_para_fks_sem_cobertura
- 20261119224550 corrige_ambiguidade_registro_renovacao
- 20261120004538 renovacao_valida_vinculo_ativo_turma
- 20261120004805 renovacao_rpc_definer_restrita
- 20261120005416 recuperacao_lease_chamada_externa
- 20261120010543 limpa_marcador_apos_reconciliacao
- 20261127023329 magika_central_configuracoes_v1
- 20261127024724 magika_central_configuracoes_seguranca_v1
- 20261127061846 magika_dashboard_snapshot_autenticado_v1
- 20261128015120 magika_dashboard_operador_leitura_alunos_grupos_acessos_v2
- 20261128015947 magika_dashboard_operador_leitura_pendencias_v3
- 20261128030124 magika_modelos_mensagens_autorizacao_preview_v1
- 20261128030145 magika_gerador_modelos_proximas_notificacoes_v1
- 20261128034701 magika_central_configuracoes_controles_v1
- 20261128035041 magika_central_seguranca_perfis_sessoes_v1
- 20261128035238 magika_central_auditoria_acessos_preferencias_v1
- 20261129181520 crm_dashboard_relatorios_20261129
- 20261129193714 magika_cursos_mvp_aditivo_v1
- 20261129193926 magika_cursos_conteudo_mvp_v1
- 20261129194200 magika_cursos_midia_cronograma_mvp_v1
- 20261129201236 magika_curso_salvar_rest_adapter_v1
- 20261129201836 magika_curso_salvar_param_compat_v1
- 20261129202243 magika_curso_save_json_fallback_v1
- 20261129202620 magika_curso_save_nested_json_v1
- 20261129202841 magika_curso_save_singleton_array_v1
- 20261129212216 magika_curso_editar_modulos_aulas_v1
- 20261130003926 revogar_truncate_trigger_papeis_api
- 20261130220741 endurecer_privilegios_crm_rls_privado

## Bloqueios
A definição original de registrar_renovacao_acesso e a transição de mutação usam a mesma chave advisory aluno:grupo antes dos locks de linha. A trigger de conflito adquire a chave após inserção da operação; revisar caminhos de pagamento alternativos e ordem de locks em todas as versões posteriores. Não há prova de ausência de deadlock.

## Segurança
Consulta remota: public 25 tabelas, magika_private 5; todas com RLS, nenhuma com privilégios de tabela SELECT/INSERT/UPDATE/DELETE/TRUNCATE/REFERENCES/TRIGGER para anon ou authenticated. Não implica ausência de acesso por RPC ou privilégios de coluna. Proposta de revalidação administrativa em database/revisoes/crm_atualizar_usuario_acesso_revalidacao.sql; validar READ COMMITTED, escritores concorrentes, ACL e regressão antes de migration.

## Testes
177 anteriormente aprovados; seis novos testes de transporte/journal e um teste opt-in de concorrência publicados, sem execução confirmada. O runner de concorrência grava fixtures em banco descartável e precisa de schema e renovacoes_sobreposicao_fixture.sql. A recuperação do journal não equivale a reinício de processo. RPCs mockadas não comprovam persistência PostgreSQL. Não liberar INTEGRACAO.
