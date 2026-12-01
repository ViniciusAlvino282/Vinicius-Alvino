# Auditoria estática de escopo — 01/12/2026
Inspeção dos 25 arquivos candidatos (não implantação):
| Versão | Evidência de controle identificada |
|---|---|
| 20261126129000 | identidade habilitada, papel, autorização temporal, locks SHARE/UPDATE |
| 20261127051203 | escopo imutável, FKs compostas, 15 constraints de bloqueio |
| 20261127052414 | triggers de pagamento propagam escopo |
| 20261127052632 | consumidores operacionais excluem fixtures |
| 20261127053107 | reivindicação/remoção, lease e identidade |
| 20261127053349 | inclusão operacional exclui fixtures |
| 20261127054234 | reserva criação, escopo e executor |
| 20261127054515 | inclusão autenticada por execução |
| 20261127055309 | marcadores e transições por lease |
| 20261127055544 | confirmação/finalização remoção por escopo |
| 20261127060500 | registro JID por execução |
| 20261127060635 | confirmação individual verifica executor |
| 20261127060808 | confirmação inclusão/múltipla por escopo; revisão profunda pendente |
| 20261127061031 | finalizações com identidade e lease |
| 20261127061152 | recuperação/reconciliação operacional exclui fixtures |
| 20261127061312 | notificações/compensação por escopo |
| 20261127062053 | prova privada de recuperação |
| 20261127063143 | autoridade simulada e efeitos persistidos |
| 20261127231200 | reconciliação remoção pelo administrador titular |
| 20261127234500 | reconciliação inclusão pelo titular |
| 20261127234600 | reconciliação criação pelo titular |
| 20261127234700 | identidade PN/LID no escopo |
| 20261128002200 | autorização do transporte, lease, titular e papel |
| 20261128010000 | reconciliação vinculada à identidade simulada |
| 20261128010500 | provisionamento/limpeza titular, revogação e bloqueios |
## Limites
Inspeção de trechos de segurança, não prova de todos os caminhos nem homologação. Priorizar testes de IDs válidos de outra execução, lease de outro executor, administrador não titular, identidade desabilitada, encerramento/revogação. Preservar constraints na origem. JWT antigo CRM: proposta local ainda não homologada. Não alterar remoto.
