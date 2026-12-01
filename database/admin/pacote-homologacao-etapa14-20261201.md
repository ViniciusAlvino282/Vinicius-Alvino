# Pacote de homologação consolidado — Etapa 14
Executar somente em ambiente local descartável. Não usar WhatsApp real, Supabase remoto ou INTEGRACAO operacional.
## Preparação
Sincronizar codex/continuidade-etapa14 sem alterar main; verificar árvore limpa e revisar commits. npm ci e npm test; registrar pass/fail/skip separadamente. Verificar workflow Windows e npm audit.
## SQL
Em clone descartável, aplicar propostas database/revisoes/crm_atualizar_usuario_acesso_revalidacao.sql, privilegios_api_defaults.sql, crm_pagamentos_pagina.sql, crm_indicadores_comerciais.sql. Executar teste_negativas_rpc_comerciais.sql. Testar admin/operador ativos, usuário inativo, parâmetros inválidos, paginação, mês local e pagamento sem pago_em. Não alterar data sem evidência.
Avaliar indices_fk_candidatos.sql com EXPLAIN e custo de escrita antes de aceitar.
## Concorrência
Executar testes opt-in concorrenciaRenovacaoEtapa14 e concorrenciaAdministrativaEtapa14 em banco descartável, com três identidades sintéticas distintas para o segundo. Confirmar bloqueio, 42501 após revogação, alvo inalterado e ausência de deadlock. Verificar URL efetiva, fixtures e limpeza.
## Transporte
Executar mutacaoCredencialEtapa14, retomadaMutacaoEtapa14, recuperacaoCriacaoEtapa14; depois ensaio persistente com interrupção, reinício, perda de resposta e reconciliação. Exigir um único efeito e zero sessões/processos/listeners residuais. IPC bilateral e somente leitura já homologados; não repetir sem motivo.
## Segurança e frontend
Inventariar consultas Appsmith, substituir JDBC postgres por RPC autenticada, testar paridade admin/operador e logout. Código dos widgets ainda não recuperado. Não retirar datasource prematuramente. Revisar erros brutos persistidos e logs restantes.
## Critério de encerramento
Relatório com commit, ambiente, resultados reais e skips; nenhum segredo. Não liberar INTEGRACAO até aceite. Migrations divergentes documentadas, reparo de histórico pendente.

## Complemento final
Executar também teste_positivas_rpc_comerciais.sql com usuario_fixture de administrador e operador. Conferir pagamentos aprovados sem matrícula (2) e sem pago_em (1), sem correção automática. CI: consultas de status e runs PR do commit 772ccca retornaram vazias; verificar diretamente Actions, incluindo push. Controle de integração revisado: origem loopback exata, publishable key, rejeição de quatro variáveis privilegiadas, sessão não persistente; não constitui validação de todas as variáveis dos workers. Registrar resultados e falhas em uma única entrega.
