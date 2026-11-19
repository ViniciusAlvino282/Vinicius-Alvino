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
