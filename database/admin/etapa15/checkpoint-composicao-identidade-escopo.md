# Checkpoint P0 — composição identidade e isolamento (02/12/2026)

Referência cbf1c35: quatro workflows concluídos com sucesso, PostgreSQL 46798985341, 13 modos e consolidação. A composição aprovada das quatro reivindicações é restrita ao catálogo + 11 migrations operacionais, não inclui as 25 migrations de integração.

## Incompatibilidade encontrada
- 20261127053107: remoção específica delega a integracao_privada.reivindicar_remocao_especifica; filtro execucao_integracao_id e titular autenticado.
- 20261127053349: inclusão em lote e específica excluem escopos de integração.
- 20261127054515: inclusão específica delega a integracao_privada.reivindicar_inclusao_especifica; identidade e escopo persistidos no lease.
- 20261127054234: criação individual/múltipla delega a funções privadas com escopo e titular.
- ensaiar_integracao_etapa15.mjs: aplica os 25 arquivos em modo contratos/composição, independentemente do ensaio de identidade operacional.
- candidata-identidade-reivindicacoes.sql foi derivada das versões pré-integração e não deve ser reaplicada sobre o catálogo composto: perderia filtros de escopo/identidade. Inverter a ordem também sobrescreveria a nova proteção.

## Portão obrigatório
NO-GO para combinação direta. Construir variante a partir das definições finais compostas, mantendo filtro de escopo em todas as leituras/escritas, titular do lease, validação de execução e ordem dos locks. Testar caminhos real/simulado, papéis, revogação, recuperação e limites, inclusive chamadas em lote. Não confundir identidade sintética da integração com credencial de produção. Nenhuma concessão de privilégios ou alteração remota autorizada.

A CI anterior não prova ausência de bypass nesta composição. Não promover scripts candidatos a migrations automáticas. Referências anteriores permanecem válidas apenas em seus respectivos escopos.
