# Reconciliação do histórico de migrations

**Projeto Supabase:** `zdxrznerbxxdxdhlhmle`  
**Branches analisadas:** `codex/preparacao-migracao-concessoes` e `codex/revisao-seguranca-acl`  
**Data da auditoria:** 2026-11-17

## Resultado

A consulta remota mais recente confirmou 29 migrations registradas, com última versão `20261117211011` (`indices_para_fks_sem_cobertura`). Os arquivos locais correspondentes usam prefixos de versão diferentes. O banco contém os principais objetos das migrations anteriores, mas não contém os objetos das migrations locais de criação automática e consolidação final.

A auditoria foi somente de leitura. Nenhuma migration foi aplicada e nenhuma linha do histórico remoto foi alterada.

## Correspondência entre histórico remoto e arquivos locais

| Versão remota registrada | Nome remoto | Arquivo local correspondente |
|---|---|---|
| `20261117014641` | `concessoes_e_reinsercao` | `20261116210000_concessoes_e_reinsercao.sql` |
| `20261117014646` | `seguranca_remocao_reconciliacao` | `20261117200000_seguranca_remocao_reconciliacao.sql` |
| `20261117014652` | `concessoes_integradas_confirmacao_presenca` | `20261118210000_concessoes_integradas_confirmacao_presenca.sql` |
| `20261117014742` | `corrige_ambiguidade_reinsercao` | `20261116230000_corrige_ambiguidade_reinsercao.sql` |
| `20261117014811` | `index_periodo_origem` | `20261116231000_index_periodo_origem.sql` |
| `20261117015017` | `fallback_duracao_primeira_concessao` | `20261116233000_fallback_duracao_primeira_concessao.sql` |
| `20261117015053` | `reivindicacao_remocao_participacao_atual` | `20261116234500_reivindicacao_remocao_participacao_atual.sql` |

A correspondência acima é baseada no nome lógico e na presença dos objetos esperados no schema remoto. O histórico do Supabase armazena versão e nome, não o conteúdo SQL original; portanto, isso não é prova de igualdade byte a byte entre os arquivos locais e os scripts originalmente executados.

## Verificações no schema remoto

| Objeto/verificação | Estado observado |
|---|---|
| `operacoes_grupo_whatsapp` | Presente |
| `periodos_acesso` | Presente |
| `grupos_whatsapp` | Presente |
| `turmas_grupos_whatsapp` | Presente |
| `tipo_concessao`, `periodo_origem_id`, `chave_idempotencia` | Presentes |
| `periodo_base_id` | Presente |
| Índice único de período por pagamento/grupo | Presente |
| RPCs de concessão, reinserção e remoção | Presentes |
| `pagamentos.grupo_id` | Ausente |
| `operacoes_criacao_grupo_whatsapp` | Ausente |
| RPCs de reserva e confirmação da criação de grupo | Ausentes |
| Índice de um grupo ativo por turma | Ausente |

A RPC remota `reconciliar_operacao_grupo_whatsapp` existe, mas sua definição ainda é a versão anterior à consolidação local. A migration final também endurece a evidência exigida pela confirmação e reconciliação.

## Migrations locais ainda pendentes no banco

- `20261117220000_criacao_grupo_whatsapp_por_turma.sql`
- `20261117235959_concessoes_confirmacao_reconciliacao_v2.sql`

Os objetos centrais dessas migrations estão ausentes no schema remoto. Elas não devem ser consideradas aplicadas.

## Estratégia segura de reconciliação

1. Preservar o histórico remoto atual; não inserir, atualizar ou excluir linhas em `supabase_migrations.schema_migrations`.
2. Não executar `supabase db push` nem reaplicar os sete arquivos antigos enquanto a correspondência de conteúdo não estiver concluída.
3. Comparar as definições atuais das funções, constraints, índices e Triggers com cada migration local que consta como aplicada no histórico remoto.
4. Registrar a correspondência validada e só então alinhar os identificadores locais às versões remotas, se o mecanismo de implantação utilizado exigir isso.
5. Tratar as duas migrations de 19/11 como pendentes, após validar suas dependências e os dados de preflight.
6. Executar ambas em PostgreSQL isolado antes de planejar qualquer aplicação no projeto remoto.

## Observação sobre o Supabase CLI

O repositório consultado contém os scripts em `database/migrations`, mas não apresenta `supabase/config.toml` nem o diretório padrão `supabase/migrations`. A configuração do mecanismo de implantação precisa ser definida antes de depender do comportamento de `supabase db push`.

## Limites desta auditoria

- Somente consultas de leitura foram executadas no Supabase.
- Não foi executado SQL de regressão em PostgreSQL.
- Não foram alterados dados, schema ou histórico remoto.
- Não foram feitas chamadas ao WhatsApp.

## Complemento da auditoria estrutural — 2026-11-17

### Comparação das sete migrations consideradas aplicadas

A leitura inicial confirmou 27 registros; a consulta posterior, em 17/11/2026, confirmou 29 registros, incluindo a migration `20261117211011` de índices para FKs. O histórico remoto foi preservado. A ordem e os identificadores remotos são preservados; os prefixos dos arquivos locais não devem ser usados para inferir a versão remota.

Foram comparados os corpos das seguintes funções locais com suas definições atuais no PostgreSQL remoto, normalizando espaços e quebras de linha:

- `solicitar_reinsercao_grupo_whatsapp`
- `reivindicar_inclusao_especifica_grupo_whatsapp`
- `reivindicar_remocao_especifica_grupo_whatsapp`
- `confirmar_remocao_grupo_whatsapp`
- `reconciliar_remocao_grupo_whatsapp`
- `ativar_matricula_apos_pagamento`
- `confirmar_inclusao_grupo_whatsapp`
- `reconciliar_inclusao_grupo_whatsapp`

Resultado: os oito corpos coincidem com as versões locais correspondentes à sequência aplicada. Isso comprova equivalência funcional desses corpos, não igualdade byte a byte dos arquivos SQL originais.

Também foram inspecionados colunas, PKs, FKs, constraints, índices, Triggers, views, opções `security_invoker`, privilégios e funções. O banco possui 12 tabelas públicas com RLS habilitado e nenhuma policy cadastrada. As views existentes usam `security_invoker=true`. As RPCs operacionais examinadas têm EXECUTE concedido a `service_role`, sem EXECUTE para `anon` ou `authenticated`.

**Ponto de segurança pendente:** dez tabelas públicas concedem privilégios amplos a `anon` e `authenticated`, inclusive `TRUNCATE`. RLS sem policies bloqueia acesso por esses papéis às linhas das tabelas, mas a concessão ampla deve ser removida ou reduzida em uma revisão de segurança antes de liberar acesso direto pelo Appsmith. Nenhuma alteração foi feita no banco remoto.

### Preflight de criação de grupos

- 2 grupos cadastrados e 2 vínculos ativos no momento da consulta.
- Os vínculos ativos observados correspondem aos grupos legados associados às turmas.
- Nenhuma turma apresentou mais de um vínculo ativo.
- A simulação lógica do backfill da migration de criação não encontrou conflito de múltiplos vínculos ativos.
- A regra de um único vínculo ativo por turma ainda não existe como índice único parcial no banco remoto.

### Correções preparadas na branch `codex/correcao-migrations-pendentes`

As duas migrations pendentes foram corrigidas em branch isolada, sem aplicação no Supabase:

1. `20261117220000_criacao_grupo_whatsapp_por_turma.sql`: o backfill agora reativa um vínculo histórico correspondente quando o grupo legado continua ativo, atualizando `updated_at`. A verificação de conflitos continua bloqueando mais de um vínculo ativo por turma.
2. `20261117235959_concessoes_confirmacao_reconciliacao_v2.sql`:
   - corrigido o delimitador do bloco anônimo para `DO $$ ... $$;`;
   - validação de produto/turma/curso usa `turmas_grupos_whatsapp`, que é a relação canônica;
   - seleção de períodos de renovação no Trigger usa a relação canônica;
   - cálculo de fuso na confirmação da renovação usa a turma ligada ao grupo pela relação canônica;
   - pagamento aprovado não perde elegibilidade de entrega/reconciliação apenas porque o produto foi desativado posteriormente;
   - reconciliação de renovação valida que o pagamento não esteja vinculado a outro grupo.

### Limites e próximos passos

- As migrations corrigidas ainda precisam ser executadas em PostgreSQL isolado com o schema-base restaurado.
- A suíte SQL ainda não foi executada após as correções.
- Os testes SQL não foram alterados nesta etapa.
- Nenhuma migration foi aplicada ao Supabase remoto; nenhum dado, função, permissão ou histórico remoto foi modificado.
- A auditoria de segurança de privilégios/RLS deverá ser tratada antes de habilitar acesso de usuários do Appsmith.

## Etapa 3 — preparação da base local

### Snapshot do schema-base

Foi criado `database/tests/schema_base_supabase.sql` a partir dos catálogos do PostgreSQL remoto, exportando somente DDL do schema `public`, sem copiar registros de negócio.

O snapshot inclui:

- 12 tabelas e 136 colunas;
- 72 constraints;
- os índices do schema público, preservando os índices que não são criados automaticamente por constraints;
- 22 funções públicas;
- 1 Trigger;
- 7 views, preservando `security_invoker=true`;
- RLS habilitado nas tabelas;
- roles locais `anon`, `authenticated` e `service_role`;
- ACLs de tabelas, views e funções observadas no banco remoto.

O snapshot representa o estado atual do schema após as sete migrations já aplicadas. Por isso, em banco local novo, **não se reaplicam as sete migrations**: restaura-se o snapshot e aplicam-se somente as duas migrations pendentes, nesta ordem:

1. `20261117220000_criacao_grupo_whatsapp_por_turma.sql`
2. `20261117235959_concessoes_confirmacao_reconciliacao_v2.sql`

O snapshot cobre o schema de aplicação `public`; não é um dump completo dos schemas gerenciados pelo Supabase (`auth`, `storage`, `realtime`). As funções públicas exportadas não apresentam referências qualificadas a esses schemas, e a suíte atual opera sobre os objetos públicos.

### Runner local

Foi criado `database/tests/run_regressao_local.ps1`. A versão validada utiliza Docker para executar o PostgreSQL localmente. Ela:

1. recebe o nome do container e do banco local por parâmetros;
2. verifica se o Docker está disponível, se o container está em execução e se a versão PostgreSQL é 17 ou superior;
3. aborta se encontrar tabelas ou views no schema `public` do banco informado, sem apagar ou sobrescrever objetos;
4. copia os arquivos SQL para o container e executa o snapshot;
5. aplica as duas migrations pendentes na ordem correta;
6. executa `criacao_grupo_whatsapp.sql` e `concessoes_grupos_whatsapp.sql`, ambos com rollback;
7. executa a limpeza explícita das fixtures utilizadas.

O runner não utiliza `MAGIKA_LOCAL_DATABASE_URL`, não usa a URL do Supabase e não contém comandos de conexão remota. O banco local deve ser criado previamente. Em caso de falha, ele pode permanecer parcialmente preenchido; uma nova tentativa deve utilizar outro banco vazio.

Para cobrir também o caminho de backfill, o runner insere uma fixture legada isolada antes da primeira migration (`seed_legacy_grupo.sql`), confirma o vínculo criado depois dela (`assert_legacy_group_backfill.sql`) e remove essa fixture ao final (`cleanup_legacy_grupo.sql`). O grupo de fixture fica em modo somente leitura e não é conectado ao WhatsApp.

### Correção das fixtures

Em `database/tests/concessoes_grupos_whatsapp.sql`, os cenários de remoção e timeout deixaram de compartilhar a turma futura. Cada cenário agora possui turma, produto, matrícula, pagamento e grupo próprios, com um único vínculo ativo por turma. As operações são consultadas pelo pagamento correspondente ao respectivo cenário.

O cabeçalho do teste de criação também foi alinhado ao fluxo de execução local.

### Estado da validação

A regressão SQL local foi executada com sucesso em PostgreSQL 17.12, em bancos locais isolados e recém-criados. Foram aprovados:

- execução do snapshot e do patch local dos 12 índices reconstruídos a partir do catálogo remoto;
- seed e backfill do grupo legado, com confirmação de um único vínculo ativo;
- execução das migrations `20261117220000` e `20261117235959`;
- testes de criação de grupo, concessão, renovação, reinserção, concorrência de remoção e timeout;
- limpeza explícita das fixtures ao final da execução.

A execução após a renomeação dos arquivos também foi aprovada no banco `magika_auditoria_reexec3`.

O teste de contrato das RPCs (`test/contratoRpcCriacaoGrupo.test.js`) também foi executado com sucesso: 3 testes aprovados e nenhuma falha.

Essa aprovação é restrita à regressão local com o snapshot complementado pelo patch de índices. Não comprova equivalência integral com o banco remoto, não substitui testes concorrentes com duas conexões independentes e não significa que as migrations foram aplicadas no Supabase operacional.

Nenhuma alteração foi aplicada ao Supabase remoto.


## Complemento da revisão de segurança — branch `codex/revisao-seguranca-acl`

A inspeção de ACLs confirmou:

- 12 tabelas físicas no schema `public`, todas com RLS habilitado e sem policies.
- Dez tabelas físicas concediam privilégios amplos a `anon` e `authenticated`, incluindo `TRUNCATE` e, no PostgreSQL 17, `MAINTAIN`.
- Views também tinham concessões explícitas amplas para esses papéis.
- As funções públicas operacionais examinadas não concediam `EXECUTE` a `anon` ou `authenticated`; as RPCs necessárias ao backend tinham concessões explícitas a `service_role`.
- Foram encontrados privilégios padrão amplos para `anon` e `authenticated` em objetos criados pelo papel `postgres` e pelo papel gerenciado `supabase_admin`.

A migration local `20261118220000_restringe_privilegios_public.sql` remove concessões de `PUBLIC`, `anon` e `authenticated` em tabelas, views, sequências e funções existentes, preservando concessões explícitas a `service_role`. Também corrige os privilégios padrão do papel `postgres` e reafirma a ACL de `ativar_matricula_apos_pagamento()`.

O papel `supabase_admin` é gerenciado pelo Supabase, é superusuário e não é membro do papel `postgres`. Portanto, a migration da aplicação não tenta alterar seus privilégios padrão: isso exigiria execução como o próprio papel gerenciado e não deve ser contornado por concessão de membership. O hardening cobre o papel `postgres`, utilizado para as migrations e objetos de aplicação. A ACL padrão de `supabase_admin` permanece documentada como escopo administrado pela plataforma.

O script `database/tests/assert_privilegios_publicos_restritos.sql` verifica os privilégios efetivos, os privilégios padrão de `postgres`, a preservação de EXECUTE para `service_role` e a permanência do RLS nas tabelas públicas.

**Nenhuma alteração de permissão foi executada no Supabase remoto.** A migration e o teste estão apenas na branch de revisão e ainda precisam passar pela regressão local/CI.


### Resultado da CI da revisão — 2026-11-18

O GitHub Actions **run #73** concluiu com sucesso na branch/PR de revisão:

- `npm ci` e `npm test`: sucesso;
- worker de criação em simulação isolada: sucesso;
- inicialização de PostgreSQL 17: sucesso;
- regressão das migrations funcionais e da migration de ACL: sucesso;
- asserção de privilégios efetivos, default ACL de `postgres`, preservação de `service_role` e RLS: aprovada;
- expiração de lease de criação antes/depois da chamada externa: aprovada;
- expiração de lease de inclusão, reconciliação conclusiva, nova reivindicação e rejeição do token antigo: aprovada;
- regressão SQL completa: sucesso.

A primeira execução da CI encontrou um erro de contrato no teste de reconciliação (a RPC retorna `text`, não um registro). O teste foi corrigido e a execução seguinte passou. A falha inicial não foi ocultada; o run #73 é a execução aprovada após a correção.

A validação ocorreu exclusivamente em PostgreSQL 17 isolado no GitHub Actions. Não houve conexão com o Supabase remoto nem chamada externa ao WhatsApp.
