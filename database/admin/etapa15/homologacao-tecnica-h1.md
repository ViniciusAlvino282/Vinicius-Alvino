# Magika CRM · Homologação técnica H1 da Etapa 15

Atualizado em 02/12/2026. H1 em andamento. Implantação **NO-GO**.

A referência inicial da branch `codex/continuidade-etapa14` é `68875740e89937989dd2e903f59f9b207d0e2751`. A referência homologada anterior, `cbf1c3506850f2275c7b2a768edaba7091e5d4a0`, cobre a composição de identidade sobre as 11 migrations operacionais. A referência definitiva da H1 está pendente.

| Bloco | Situação | Critério pendente |
| --- | --- | --- |
| A · Composição SQL | Validação funcional local com 11 + 25 migrations | Ampliar a cobertura de elegibilidade e autorização nos caminhos alternativos e confirmar a CI do novo candidato. |
| B · Workers | Ciclo integrado com Auth sintético e transporte persistente | Autenticação dedicada dos workers operacionais, controles até o início de mutação e políticas próprias de criação e notificações. |
| C · Concorrência e recuperação | Concorrência de lote e revogação após reivindicação comprovadas localmente | Completar a matriz de revogação, expiração, interrupção, reinício e reconciliação. |
| D · Central de Operações | Linha de desenvolvimento Appsmith identificada em `feature/dashboard-rpc-seguro` (`87e2b68fd0c7ff884c0bbbec3390e0ce3356f45c`) | Integrar a consulta, validar HTTP autenticado, erros e permissões com o Appsmith. |
| E · Pacote | Instalação e reversão das quatro definições compostas verificadas | Pacote definitivo, reversão pós-escritas, regressão integral, procedimento e referência H1. |

## Evidência do candidato inicial

- Quatro workflows de push concluídos com sucesso em `6887574`. O PostgreSQL executou os 13 modos e a consolidação. O job de composição `143470402279` executou a regressão funcional legada antes da instalação do candidato. [PostgreSQL](https://github.com/ViniciusAlvino282/Vinicius-Alvino/actions/runs/46884054765) · [Assinaturas](https://github.com/ViniciusAlvino282/Vinicius-Alvino/actions/runs/46884054853) · [Windows](https://github.com/ViniciusAlvino282/Vinicius-Alvino/actions/runs/46884054937) · [Criação de grupos](https://github.com/ViniciusAlvino282/Vinicius-Alvino/actions/runs/46884055018)
- `npm.cmd test` no checkpoint inicial retornou código 0, com 277 aprovados, zero falhas e dois ignorados. Os ignorados requerem as fixtures PostgreSQL específicas dos testes de concorrência administrativa e de renovação versus remoção.

## Evidência da composição funcional

- `node database/tests/run_catalogo_crm_etapa14.mjs --integracao-composicao` retornou código 0 no PostgreSQL descartável. O runner instalou o candidato, clonou o catálogo para o teste funcional e manteve os 21 bloqueios validados no banco de origem. O clone executou 54 casos de fronteira em reivindicações específicas, em lote e simuladas, mais 20 recusas de identidade com comparação da fila. A configuração do bot e a configuração da execução foram exercitadas com valores distintos.
- Três conexões independentes comprovaram vencedor único no lote, estado prévio antes do COMMIT, persistência da tentativa e do lease após o COMMIT e bloqueio e efetivação da revogação. O ensaio verificou apenas a presença do lease nos resultados auditáveis.
- O fluxo com os entrypoints dos workers percorreu criação individual e múltipla, inclusão, renovação, notificações, remoção e reinserção compensatória. O transporte WhatsApp simulado persistiu efeitos no PostgreSQL. As perdas de resposta após COMMIT preservaram os efeitos e a repetição da confirmação não duplicou a mutação. O Auth dos workers nesse fluxo usa uma ponte sintética que aplica o papel e as claims da fixture no SQL.
- Os 31 contratos da integração e os privilégios do papel técnico passaram antes e depois da aplicação. Conexões separadas confirmaram o rollback transacional, a restauração das quatro definições após COMMIT e a preservação dos contratos, ACLs e proprietários registrados.
- O limite de inclusão e remoção simulado é privado por execução, com padrão 3 e faixa 1–10 em laboratório. O limite operacional continua vinculado ao bot da sessão autenticada. O candidato consulta o limite uma vez por reivindicação e conserva a ordem de locks da autorização existente.

## Portões de implantação

A homologação usa PostgreSQL e WhatsApp simulados. O preflight remoto efetivo, a versão visual final do Appsmith, os consumidores externos, o pareamento, o WhatsApp real e a autorização explícita de implantação permanecem pendentes. Os candidatos seguem em `database/admin/etapa15` com guard de laboratório.
