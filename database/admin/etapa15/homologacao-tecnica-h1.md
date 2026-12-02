# Magika CRM · Homologação técnica H1 da Etapa 15

Atualizado em 02/12/2026. H1 em andamento. Implantação **NO-GO**.

A referência inicial da branch `codex/continuidade-etapa14` é `68875740e89937989dd2e903f59f9b207d0e2751`. A referência homologada anterior, `cbf1c3506850f2275c7b2a768edaba7091e5d4a0`, cobre a composição de identidade sobre as 11 migrations operacionais. A referência definitiva da H1 está pendente.

| Bloco | Situação | Critério pendente |
| --- | --- | --- |
| A · Composição SQL | Validação funcional com 11 + 25 migrations. Autorização e início operacionais recusam vínculo revogado. | Fechar os caminhos alternativos de autorização e os contratos dos processos operacionais no Bloco B. |
| B · Workers | Criação individual e múltipla, política de tentativas e ciclo SQL/WhatsApp sintético exercitados. | Migrar os quatro entrypoints operacionais da credencial privilegiada para identidades dedicadas. Homologar a autenticação e os marcadores de todos os workers com o cliente real. |
| C · Concorrência e recuperação | Lote, corrida no marcador, revogação e interrupção com persistência verificados. | Completar a matriz de reconciliação negativa conclusiva e falha temporária, e testar interrupção e reinício dos processos operacionais completos. |
| D · Central de Operações | Interface candidata publicada em `codex/homologacao-tecnica-h1`. REST real validado no PostgREST descartável. | Validar ações administrativas e a integração no runtime de homologação do Appsmith. |
| E · Pacote | Aplicações sequencial e integral de 42 etapas, falha intermediária e reversão da criação com nova tentativa preservada. | Consolidar a variante definitiva após B, C e D e registrar a referência homologada. |

## Evidência do candidato inicial

- Quatro workflows de push concluídos com sucesso em `6887574`. O PostgreSQL executou os 13 modos e a consolidação. O job de composição `143470402279` executou a regressão funcional legada antes da instalação do candidato. [PostgreSQL](https://github.com/ViniciusAlvino282/Vinicius-Alvino/actions/runs/46884054765) · [Assinaturas](https://github.com/ViniciusAlvino282/Vinicius-Alvino/actions/runs/46884054853) · [Windows](https://github.com/ViniciusAlvino282/Vinicius-Alvino/actions/runs/46884054937) · [Criação de grupos](https://github.com/ViniciusAlvino282/Vinicius-Alvino/actions/runs/46884055018)
- `npm.cmd test` no checkpoint inicial retornou código 0, com 277 aprovados, zero falhas e dois ignorados. Os ignorados requerem as fixtures PostgreSQL específicas dos testes de concorrência administrativa e de renovação versus remoção.

## Evidência da composição funcional

- `node database/tests/run_catalogo_crm_etapa14.mjs --integracao-composicao` retornou código 0 no PostgreSQL descartável. O runner instalou o candidato, clonou o catálogo para o teste funcional e manteve os 21 bloqueios validados no banco de origem. O clone executou 54 casos de fronteira em reivindicações específicas, em lote e simuladas, mais 20 recusas de identidade com comparação da fila. A configuração do bot e a configuração da execução foram exercitadas com valores distintos.
- Três conexões independentes comprovaram vencedor único no lote, estado prévio antes do COMMIT, persistência da tentativa e do lease após o COMMIT e bloqueio e efetivação da revogação. O ensaio verificou apenas a presença do lease nos resultados auditáveis.
- O fluxo com os entrypoints dos workers percorreu criação individual e múltipla, inclusão, renovação, notificações, remoção e reinserção compensatória. O transporte WhatsApp simulado persistiu efeitos no PostgreSQL. As perdas de resposta após COMMIT preservaram os efeitos e a repetição da confirmação não duplicou a mutação. O Auth dos workers nesse fluxo usa uma ponte sintética que aplica o papel e as claims da fixture no SQL.
- Os 31 contratos da integração e os privilégios do papel técnico passaram antes e depois da aplicação. Conexões separadas confirmaram o rollback transacional, a restauração das quatro definições após COMMIT e a preservação dos contratos, ACLs e proprietários registrados.
- O limite de inclusão e remoção simulado é privado por execução, com padrão 3 e faixa 1–10 em laboratório. O limite operacional continua vinculado ao bot da sessão autenticada. O candidato consulta o limite uma vez por reivindicação e conserva a ordem de locks da autorização existente.
- A primeira composição funcional foi publicada em `994d3db8183fd664e987a1e19b76291b0baacf7c`. Conferidos pela API os quatro workflows, os 13 modos PostgreSQL e a consolidação. Foram inspecionados `resultado.json` e `execucao.log` no artefato `15606207565` do job de composição `143481759793`. [GitHub Actions](https://github.com/ViniciusAlvino282/Vinicius-Alvino/actions/runs/46887313426)
- O candidato `43f6cb5aabce36aa14da5e06f4591a0f70342ba1` teve quatro workflows e 13 modos PostgreSQL mais consolidação aprovados. O conteúdo do artefato `15609032830` do job `143497025706` confirmou criação, revogação, REST e perda de resposta após COMMIT. [GitHub Actions](https://github.com/ViniciusAlvino282/Vinicius-Alvino/actions/runs/46891640958)
- Em laboratório, a transição pública operacional passou a conferir novamente o vínculo para `autorizar` e `iniciar`. O ensaio usou um lease válido persistido antes da revogação. As duas chamadas posteriores foram recusadas e preservaram os marcadores. O caminho de retorno continua vinculado à credencial registrada para recuperar tentativas em curso.
- Reivindicar notificações operacionais e registrar o início do envio agora também exige o vínculo ativo. O ensaio passou com 4, 5 e 6 tentativas e um limite do bot de 3. Apenas a operação de 4 tentativas recebeu o lease, com incremento a 5. A revogação recusou o início com lease válido. Os dois wrappers preservam assinatura, proprietário e ACL e usam o escopo operacional da função privada.

## Criação, recuperação e Central de Operações

- A política aprovada usa `configuracoes_bot.limite_tentativas` para criação, com padrão 3 e faixa 1–10. `tentativas_externas` contabiliza o início autorizado de forma atômica, por operação, e o limite considera o histórico da turma no mesmo escopo. O contador legado de reservas fica disponível. A simulação lê a configuração de um bot sintético desvinculado da operação real. Notificações conservam o teto de cinco.
- O reagendamento técnico aguarda um minuto depois de falha anterior ao marcador. Falhas internas consecutivas têm um limite separado, com o mesmo valor configurado. Essa política conserva o orçamento de chamadas externas e impede que uma sequência de reservas com falhas se repita indefinidamente.
- O modo `--integracao-composicao` passou localmente com 18 fronteiras de criação, lease incorreto, expiração antes e depois do início, concorrência pelo marcador, revogação antes do início e repetição após COMMIT. A perda da resposta do marcador deixou uma tentativa e zero efeitos. Depois do reinício do transporte, a consulta sem prova preservou a operação indeterminada. Em inclusão, o mesmo efeito permaneceu disponível no transporte reiniciado. O teste de revogação em três conexões cobriu reivindicação, autorização e início da inclusão.
- A consulta administrativa expõe apenas a projeção de operações esgotadas, indeterminadas e falhas definitivas reconhecidas. O PostgREST real e descartável retornou 200 para administrador e operador no RPC e no snapshot. Foram cinco respostas negativas esperadas para ausência de bearer, assinatura incorreta, expiração, perfil ausente e limite de consulta inválido.
- A branch Appsmith usa a base de desenvolvimento `87e2b68fd0c7ff884c0bbbec3390e0ce3356f45c`. O commit `84fdc380b21f75484dffc2f2474f43654ccaddd3` exibe a fila no snapshot autenticado e corrige uma asserção de navegação que já falhava na base. Os 56 testes Node passaram. O workflow existente não dispara nessa branch. [Commit Appsmith](https://github.com/ViniciusAlvino282/plataforma-crm-appsmith/commit/84fdc380b21f75484dffc2f2474f43654ccaddd3)

## Pacote candidato

- `node database/admin/etapa15/gerar-pacote-operacional.mjs <diretório-vazio> --composicao-h1` gera SQL bloqueado e manifesto com 42 etapas, hashes SHA-256 e normalização UTF-8/LF. O SHA-256 do SQL ensaiado é `d8160c8e1672c616454be4cb1b6b2a4feb2d62a7fe45a173a4793512e80ff4f9`.
- `node database/tests/run_catalogo_crm_etapa14.mjs --ensaiar-reversao-candidata <evidência.json>` passou com falha injetada antes da proposta de consultas CRM, rollback de papéis e esquema, equivalência entre catálogos integral e sequencial e preservação das 22 operações originais nas duas aplicações. A normalização de finais de linha fez a reversão legada passar também em Windows.
- Uma criação indeterminada gravada depois do COMMIT permaneceu com uma tentativa registrada após restaurar as definições anteriores da reserva e do marcador. A comparação em conexões independentes confirmou dados idênticos, ACLs, proprietários e contratos restaurados. O ensaio preserva a coluna de contagem.

## Portões de implantação

A homologação usa PostgreSQL e WhatsApp simulados. O preflight remoto efetivo, a versão visual final do Appsmith, os consumidores externos, o pareamento, o WhatsApp real e a autorização explícita de implantação permanecem pendentes. Os candidatos seguem em `database/admin/etapa15` com guard de laboratório.
