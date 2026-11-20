# Magika CRM — PoC de automação de cursos e grupos WhatsApp

Este repositório reúne a prova de conceito para organizar a operação de cursos, pagamentos, matrículas, períodos de acesso e participação dos alunos em grupos WhatsApp.

O objetivo desta etapa é experimentar os fluxos, validar a integração entre Node.js, Supabase e WhatsApp, identificar problemas e evoluir o código de forma incremental. **Ainda não é um produto final de produção.**

## Escopo atual da PoC

- Cadastro e organização de cursos, turmas, alunos, produtos, matrículas e pagamentos.
- Separação entre pagamento aprovado, matrícula ativa, período de acesso e participação no grupo.
- Preparação de operações de inclusão, remoção, renovação e reinserção de alunos.
- Criação controlada de grupos WhatsApp por turma, com confirmação do grupo e do primeiro participante.
- Workers Node.js para processar operações usando Baileys.
- Supabase/PostgreSQL como persistência, fila de operações e execução de RPCs.

A estratégia de pagamentos considerada é a centralização gradual no Mercado Pago, mantendo a Hotmart durante a transição. Os fluxos devem continuar permitindo registros de outras origens previstos no modelo.

## Tecnologias

- Node.js (ES Modules)
- Baileys (@whiskeysockets/baileys)
- Supabase JS
- Supabase / PostgreSQL
- GitHub Actions e Node Test Runner

## Organização do código

| Caminho | Responsabilidade |
|---|---|
| `src/` | Workers, adaptadores WhatsApp, integração Supabase e fluxos de operação |
| `database/migrations/` | Migrations SQL versionadas |
| `database/tests/` | Testes de regressão SQL com fixtures transacionais |
| `test/` | Testes automatizados Node.js |
| `docs/` | Plano e documentação do projeto |
| `database/revisoes/` | Reconciliação e propostas de revisão do banco |

## Comandos úteis

Instalar dependências:

```bash
npm ci
```

Executar testes automatizados:

```bash
npm test
```

Executar o worker de criação de grupos em simulação:

```bash
npm run worker-criacao-grupos
```

O modo padrão desse worker é `SIMULACAO`: usa mocks e não inicia Baileys nem conecta ao Supabase remoto.

Executar o worker contra o Supabase real, simulando exclusivamente o WhatsApp:

```bash
WORKER_CRIACAO_MODE=INTEGRACAO
WORKER_CRIACAO_TURMA_ID=<UUID_DA_TURMA_DE_TESTE>
WORKER_INTEGRACAO_CONFIRMA_TURMA_TESTE=SIM
npm run worker-criacao-grupos-integracao
```

O modo `INTEGRACAO` usa `SUPABASE_URL` e `SUPABASE_SECRET_KEY`, executa as RPCs reais e não inicia Baileys. A turma precisa ser exclusiva para testes e possuir primeiro aluno elegível. A criação simulada será persistida no banco e não é removida automaticamente, preservando o histórico para inspeção.

Outros scripts disponíveis podem ser consultados em `package.json`.

## Banco de dados

As migrations da aplicação ficam em `database/migrations/`. O histórico remoto do Supabase foi reconciliado com os arquivos anteriores e recebeu as migrations de criação de grupos por turma, consolidação das concessões e correção da RPC de renovação.

Os testes SQL em `database/tests/` criam dados fictícios dentro de transações e terminam com `ROLLBACK`, sem manter as fixtures no banco.

A documentação da reconciliação está em [database/revisoes/reconciliacao_historico_migrations.md](database/revisoes/reconciliacao_historico_migrations.md).

## Estado de desenvolvimento

- Branch de trabalho: `codex/auditoria-correcoes-iniciais`.
- As migrations atuais de criação de grupos e concessões foram aplicadas no projeto Supabase da PoC.
- Os testes SQL de criação de grupo e concessões foram executados com sucesso.
- O workflow do GitHub Actions executa `npm test` e a simulação isolada do worker.
- A branch de trabalho ainda não foi incorporada à `main`.

## Configuração local

Copie `.env.example` para `.env` e preencha as variáveis necessárias para o fluxo que deseja experimentar. Não versione credenciais, tokens ou arquivos de sessão do WhatsApp.


## Preparacao dos testes funcionais

Os tres workers de grupo agora aceitam `INTEGRACAO`: criacao, inclusao e remocao. Nesse modo usam as RPCs do Supabase remoto, mas nenhum deles inicia Baileys. O adaptador simulado de participantes aceita `WORKER_INTEGRACAO_PARTICIPANTES_INICIAIS` para representar quem ja esta no grupo. A simulacao existe apenas na memoria de cada processo; nao e uma consulta real ao WhatsApp.

O roteiro `npm run test:integracao-supabase` percorre criacao, inclusao do primeiro aluno, registro de renovacao, segunda inclusao e verificacao dos periodos. Ele requer uma turma de teste com um unico primeiro aluno elegivel, pagamento aprovado e matricula ativa, alem de produto de renovacao ativo do tipo `periodo_acesso` vinculado ao contexto correto. Configure os IDs e a confirmacao na `.env` conforme `.env.example`. O roteiro usa `registrar_renovacao_acesso` com referencia externa unica e **altera o Supabase remoto**. As fixtures nao sao apagadas automaticamente; remova-as depois de conferir as evidencias.

Para testar inclusao ou remocao isoladamente, use `WORKER_INCLUSAO_MODE=INTEGRACAO` ou `WORKER_GRUPOS_MODE=INTEGRACAO`, com o respectivo `*_OPERACAO_ID`, `WORKER_INTEGRACAO_CONFIRMA_TURMA_TESTE=SIM` e participantes iniciais simulados. Cada worker reivindica apenas a operacao informada.

**Estado de validacao:** o codigo e os testes automatizados foram adicionados a branch, mas ainda falta executar o roteiro Node contra o Supabase real e verificar os resultados. Os testes SQL transacionais existentes continuam cobrindo os contratos do banco. O modo INTEGRACAO nao substitui a futura homologacao real com WhatsApp, especialmente identidade PN/LID, permissoes de administrador e resultados externos.

Checklist da proxima rodada: executar `npm test`; preparar fixtures isoladas; executar `npm run test:integracao-supabase`; inspecionar grupo, participacoes, pagamentos e periodos; executar inclusao/remocao isoladas; revisar notificacoes e reconciliacoes; limpar as fixtures; somente depois homologar as chamadas WhatsApp reais.


### GitHub Actions: testes automatizados no projeto atual

O workflow `.github/workflows/magika-testes.yml` executa `npm ci`, verificacao de sintaxe e `npm test` automaticamente em push para `codex/auditoria-correcoes-iniciais` e em pull requests, **sem secrets**. O arquivo `package-lock.json` ja esta versionado.

A integracao que grava no Supabase e separada: requer acionamento manual (`workflow_dispatch`), selecao da branch de auditoria, `executar_integracao=true`, confirmacao literal `TESTE_ISOLADO` e tres UUIDs de fixture. Antes da primeira mutacao o roteiro confere nomes de teste, matricula ativa, pagamento aprovado, produto compativel e ausencia de grupo ativo. **Nao execute com registros reais do negocio.**

Configure em **GitHub > Settings > Secrets and variables > Actions > Repository secrets** os secrets `MAGIKA_SUPABASE_URL` e `MAGIKA_SUPABASE_SECRET_KEY`, referentes ao **Supabase atual do Magika-CRM**. Nao existe dependencia de GitHub Environment nem de segundo projeto Supabase. Nunca copie credenciais para codigo ou logs. A integracao e manual, restrita a branch de auditoria e exige confirmacao literal e UUIDs de fixture.

Para preparar os registros, execute `database/tests/fixture_integracao_persistente.sql` no SQL Editor **do Supabase atual** e guarde `turma_id`, `aluno_id` e `produto_renovacao_id` retornados. A fixture e persistente e exclusiva de uma rodada: apos uma execucao, nao reutilize a mesma turma. O roteiro nao faz limpeza automatica; o descarte da fixture deve ser feito no Supabase atual apos inspecao dos resultados, respeitando os relacionamentos do banco.

**Limitacao GitHub:** workflows novos com `workflow_dispatch` so ficam disponiveis para acionamento manual quando o arquivo do workflow tambem existir na branch padrao do repositorio. Como estamos preservando a `main`, o disparo manual pode nao aparecer ainda. Os testes por `push` na branch de auditoria podem rodar sem esse requisito; a habilitacao do disparo manual exige promover o workflow revisado para a branch padrao em uma etapa posterior. Nao habilite a integracao via `push` com credenciais para contornar isso.


Execucao controlada da fixture de integracao: a branch de auditoria utiliza um marcador de commit unico para disparar o roteiro com WhatsApp simulado. Apos a rodada, o marcador sera retirado do workflow; a fixture persistente sera revisada antes de limpeza.

Rodada de integracao com fixture 7190c298: disparo unico controlado na branch de auditoria.

## Diagnostico de identidade PN/LID

`src/avaliadorIdentidade.js` recebe PNs e LIDs normalizados pelo diagnostico e usa a mesma regra de nono digito brasileiro que o adaptador. O log `avaliacao_identidade` registra apenas o estado e um motivo categorico:

- `confirmada` indica PN exato da sessao.
- `consistente_nao_autorizada` indica evidencias coerentes de nono digito e LID.
- `inconclusiva` indica evidencia insuficiente.
- `divergente` indica incompatibilidade entre os identificadores avaliados.

Todos os estados retornam `autorizaWorkers: false`. A decisao do diagnostico continua separada: apenas o PN exato da sessao produz codigo `0`, e um PN divergente continua produzindo codigo `2`, mesmo com evidencias compostas coerentes.

A consulta complementar exige `WA_POC_MODO_HOMOLOGACAO=SIM`, `WA_POC_AUTORIZO_CONSULTA_IDENTIDADE=SIM` e `WA_AUTH_DIR` com o caminho absoluto canonico da sessao existente `.wa-poc-homologacao-02`. O modo interrompe a execucao se receber um QR. A sessao deve ter uso exclusivo durante a execucao, pois a verificacao do caminho nao impede substituicoes posteriores por outro processo.

Para validar o avaliador e a integracao com mocks, sem iniciar workers:

```sh
node --experimental-vm-modules --unhandled-rejections=strict --test test/avaliadorIdentidade.test.js test/diagnosticoPareamentoPoc.test.js
```
