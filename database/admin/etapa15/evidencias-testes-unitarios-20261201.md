# Evidências de continuidade — 01/12/2026

Node v22.16.0, execução isolada de node --test test/*.test.js contendo somente os dois arquivos de teste novos. 13 aprovados, 0 falhas, 0 ignorados, duração total 249,77 ms. Cinco blobs recuperados e comparados com git hash-object:
- processos_homologacao_etapa15.mjs a88d64e55e1fbc7dceb557fd56a11fc72177c8cd
- processosHomologacaoEtapa15.test.js fb041ed2f0e448939205270401960a90a21fc866
- contratosWorkersEtapa15.test.js 23851870180f3065288cc60c0369a4cb0e8169f9
- contratos_workers_etapa15.mjs 26d4d07b2d10ce12af93a465e697446aeb2d520b
- preflight-contratos-workers.sql 222af243ea2dff60e3608bee458667e7350615e3
O teste de contratos usa mocks; não executa SQL. Os cinco testes de processos executam utilitário Node e subprocessos locais, não Docker/psql. Não equivale à suíte integral.

Alterações desta rodada: fd25848 compara ACLs efetivas de todas as tabelas/papéis antes/depois; 6f943de protege ambiente e compara perfis CRM após negativas; 6c817c1 compara filas, períodos, participações e usa IDs específicos de operações quando disponíveis; 02fed8e limita grants compensatórios a authenticated/service_role e relata alterações de outros papéis; a84d265 classifica referências contra catálogo e ordem incluindo RENAME. Inventário lexical não resolve sobrecargas, colunas, SQL dinâmico ou dependências de execução; script ampliado ainda não executado. Reconciliacao deve exigir fixtures específicas em vez de fallback para ID de criação para comprovar cada caso. ACL de outros papéis exige revisão antes de qualquer implantação. Nenhum SQL novo executado: Docker e psql indisponíveis no laboratório atual. Não houve Codex, alteração remota, merge ou WhatsApp real; INTEGRACAO bloqueada.
