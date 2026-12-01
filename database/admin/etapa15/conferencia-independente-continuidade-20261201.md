# Conferência independente de continuidade — 01/12/2026

Referências: f6a971bd52b7e1001b81311db7e2f991833bd6d4 (base dos contratos), d7024d4b7d4b1cf02a79624293e6f55ca2db2041 (branch revisada). Somente leitura no Supabase. A branch avançou 75 commits desde a primeira referência; não duplicar as propostas e os testes já existentes.

## Contratos P0
| RPC | Origem | Parâmetros | Retorno |
|---|---|---|---|
| validar_renovacao_antes_mutacao_whatsapp | 20261126123000 | p_operacao_id,p_worker_id,p_lease_token: uuid | jsonb autorizada, motivo ou valida_ate |
| validar_primeira_concessao_antes_mutacao_whatsapp | 20261126124000 | os três UUIDs anteriores, p_jid text | jsonb autorizada/motivo |
| proxima_compensacao_whatsapp | 20261126125000; wrapper posterior 20261127061312 | nenhum | uuid ou null |
| preparar_correlacao_criacao_whatsapp | 20261126126000 | três UUIDs, p_referencia,p_nome,p_conta,p_ambiente text | text preparado/colisao/bloqueado |
| transicionar_mutacao_whatsapp | 20261126125000 | três UUIDs, p_fase,p_jid text | boolean |

Conferência estática dos argumentos e retornos nos consumidores workerInclusaoGrupos.js, correlacaoCriacaoGrupo.js e mutacaoWhatsApp.js. SELECT to_regprocedure das cinco assinaturas no remoto retornou false em todas. Consulta de catálogo também não encontrou as cinco dependências diretas nomeadas (pn_cadastrado_elegivel, primeira_concessao_operacional, calcular_renovacao_whatsapp, bloquear_renovacao_whatsapp, inclusao_elegivel_para_mutacao), as colunas de mutação/compensação e correlação examinadas, nem investigacoes_criacao_whatsapp. Não se trata de inventário transitivo completo.

## Ordem proposta e critérios
Reutilizar proposta-contratos-workers-seguranca.md: sequência candidata de quatro migrations previamente ensaiadas, avaliar 122000/123000 (renovação), 124000 (elegibilidade), 125000 (fases de mutação, compensação, índices), 126000 (correlação), 127000/128000 (proteções). Tratar 129000 e posteriores como integração separada. O wrapper de compensação posterior depende de integracao_privada; não copiar isoladamente. Não reaplicar histórico no remoto. Retorno bloqueado de correlação deve impedir a chamada externa; retorno booleano só autoriza em true; uuid nulo encerra ciclo. Testar lease expirado/inválido, concorrência, colisão, compensação, identidade, rollback e ausência de efeitos externos.

## Segurança, CI e Appsmith
Propostas existentes ensaio-revogacao-truncate.sql e ensaio-revogacao-execute-privado.sql: seis tabelas e nove assinaturas, respectivamente, com rollback; revisar especialmente a concessão ampla a todos os papéis atualmente beneficiados por PUBLIC (evitar materializar grants desnecessários; preferir allowlist comprovada e validar negativas). No ensaio TRUNCATE, adicionar comparação dos demais privilégios e papéis antes/depois como critério de aceite. Não executar remoto.
Workflow homologacao-catalogo-etapa15.yml já existe com 11 modos, PostgreSQL 17 descartável, sem credenciais de produção, consolidação por SHA e falha se faltar evidência. Consulta de status de d7024d4 retornou zero statuses e zero runs filtrados por PR; resultado hospedado desconhecido. O relatório existente registra 42/42 testes Node em suíte parcial; não são evidência de PostgreSQL.
Auditoria Appsmith já documenta 32 referências Q_ (3 Auth, 29 RPC) em master 1485312; busca independente no conector por datasource/pluginId/SELECT/REST_API não retornou resultados. Não houve inspeção independente do export completo nem do deploy. Faltam inventário de órfãos, cobertura de operações comerciais e testes admin/operador.
Não houve execução de PostgreSQL local nesta conferência, liberação INTEGRACAO, WhatsApp real, merge ou alteração de catálogo remoto.
