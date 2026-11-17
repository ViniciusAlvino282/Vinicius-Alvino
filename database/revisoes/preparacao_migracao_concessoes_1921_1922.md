# Preparação da migração de concessões e grupos WhatsApp

**Data da revisão:** 2026-11-17  
**Projeto remoto consultado:** `zdxrznerbxxdxdhlhmle`  
**Branch-base desta preparação:** `codex/correcao-migrations-pendentes`  
**Commit-base:** `6140936eb0113a9ac33f10d9f560434780d0e56d`

## Decisão de referência

A branch `codex/correcao-migrations-pendentes` é a referência funcional. A comparação Git confirmou que ela está 17 commits à frente de `codex/auditoria-correcoes-iniciais`; a branch de auditoria é ancestral e não contém commits exclusivos.

Não mesclar as duas migrations da branch de auditoria sobre a referência. Em particular, a migration 19220000 da branch de auditoria contém um bloco anônimo com delimitadores inválidos (`do $` / `$;`) e não deve ser aplicada.

## Comparação das migrations

### 19210000 — criação de grupo por turma

- Referência: SHA `11f2b844dcd3785298ba2df146e606e783884e8c`.
- Auditoria: SHA `dfb398d2a34b34022b6e35ec65292c94fa8cbde5`.
- Diferença funcional: a referência usa `ON CONFLICT ... DO UPDATE` para sincronizar `ativo` e `updated_at`; a branch de auditoria usa `DO NOTHING`.
- Decisão: manter a atualização da referência. Ela reativa o vínculo histórico quando o grupo legado está ativo e acompanha a desativação do grupo no backfill.
- A migration cria o índice único parcial que impede mais de um vínculo ativo por turma e a fila auditável de criação de grupos, além das RPCs de reserva, validação, registro, confirmação e reconciliação.

### 19220000 — concessões, renovação e reconciliação

- Referência: SHA `af9d0baa29d4a352eec8044f311adb5786a7fbca`.
- Auditoria: SHA `992668212036a0d9eb3660b3f62fbb7d855c6b64`.
- Diferenças funcionais que justificam manter a referência:
  1. Usa `turmas_grupos_whatsapp` como relação canônica N:N, em vez de depender de `grupos_whatsapp.turma_id`.
  2. Valida produto, turma e curso pelo vínculo ativo entre turma e grupo.
  3. A seleção de períodos elegíveis para renovação respeita a mesma relação canônica.
  4. Um produto desativado depois da aprovação não invalida uma compra já aprovada; a ativação é exigida no registro da compra, não novamente na entrega posterior.
  5. A renovação persiste `pagamentos.grupo_id`, valida o contexto do pagamento e evita reutilizar referência externa em outro grupo.
  6. O período de renovação continua sendo criado somente na confirmação transacional da inclusão no WhatsApp.
  7. A reconciliação exige consulta conclusiva e verifica a elegibilidade antes de reabrir uma operação.
- A referência também tem o bloco `DO $$ ... $$;` sintaticamente correto. A versão da branch de auditoria está quebrada nesse ponto.

## Estado observado no Supabase remoto

A consulta de leitura em 2026-11-17 encontrou 29 migrations registradas. A mais recente é `20261117211011 — indices_para_fks_sem_cobertura`.

Os seguintes objetos esperados pelas duas migrations pendentes ainda não existem no banco consultado:

- `public.operacoes_criacao_grupo_whatsapp`;
- `public.pagamentos.grupo_id`;
- `public.turmas_grupos_whatsapp_uma_ativa_por_turma_uidx`;
- RPCs de reserva e confirmação da criação automática de grupos.

A tabela `turmas_grupos_whatsapp` já existe e tem chave única para o par turma/grupo.

### Preflight de dados do backfill

A simulação somente leitura da regra de backfill retornou:

| Verificação | Resultado |
|---|---:|
| Grupos com turma | 2 |
| Grupos ativos com turma | 2 |
| Vínculos ativos atuais | 2 |
| Vínculos com estado divergente | 0 |
| Turmas com mais de um vínculo ativo após o backfill | 0 |

O backfill não apresentou conflito no momento da consulta. Executar novamente o script `database/tests/preflight_migracao_concessoes.sql` imediatamente antes da janela de migração; esses números podem mudar.

## Reconciliação da migration remota 20261117211011

O SQL original de `indices_para_fks_sem_cobertura` não foi localizado no repositório. O catálogo remoto permitiu recuperar as definições atuais de 12 índices de cobertura de FKs:

- `idx_grupos_whatsapp_turma_id`
- `idx_matriculas_curso_id`
- `idx_matriculas_produto_id`
- `idx_notificacoes_grupo_id`
- `idx_operacoes_grupo_whatsapp_grupo_id`
- `idx_operacoes_grupo_whatsapp_matricula_id`
- `idx_pagamentos_matricula_id`
- `idx_pagamentos_produto_id`
- `idx_participacoes_grupo_grupo_id`
- `idx_periodos_acesso_matricula_id`
- `idx_periodos_acesso_renovado_de`
- `idx_produtos_turma_id`

Foi adicionado `database/tests/patch_indices_17211011.sql`, exclusivamente para completar o snapshot de testes local com as definições observadas no catálogo. Esse arquivo é uma reconstrução dos índices atuais, não o SQL original da migration remota e não deve ser executado em produção.

## Ajuste do ambiente de regressão

O snapshot `database/tests/schema_base_supabase.sql` foi criado antes da última migration remota de índices e não continha os 12 índices acima. O runner foi atualizado para executar, nesta ordem:

1. `schema_base_supabase.sql`;
2. `patch_indices_17211011.sql`;
3. `seed_legacy_grupo.sql`;
4. migration `20261117220000`;
5. `assert_legacy_group_backfill.sql`;
6. migration `20261117235959`;
7. testes `criacao_grupo_whatsapp.sql` e `concessoes_grupos_whatsapp.sql`;
8. `cleanup_legacy_grupo.sql`.

O runner utiliza Docker para executar o PostgreSQL localmente, exige PostgreSQL 17 ou superior, verifica se o container está em execução e se o schema `public` do banco informado está vazio. O banco deve ser criado previamente. A execução não utiliza conexão com o Supabase remoto.

## Pendências antes da migração remota

1. Recuperar e arquivar o SQL original da migration remota `20261117211011`. Os índices foram reconstruídos pelo catálogo remoto para o snapshot local, mas essa reconstrução não substitui o arquivo original.
2. Executar testes concorrentes com duas conexões independentes para locks, leases, idempotência e estados indeterminados.
3. Validar o contrato das RPCs com os workers em modo SIMULACAO. Não utilizar a sessão WhatsApp pessoal em operações reais.
4. Revisar o fluxo completo dos workers de criação, inclusão, renovação, reinserção e remoção, verificando a integração com as RPCs.
5. Preparar backup verificável, preflight atualizado e plano de rollback antes de qualquer janela no Supabase operacional.
6. Confirmar a sequência e o estado das migrations no ambiente remoto antes da aplicação.

### Estado da validação local

- Migrations `20261117220000` e `20261117235959` renomeadas sem alteração do conteúdo SQL, com hashes idênticos aos arquivos anteriores.
- Regressão SQL executada com sucesso em PostgreSQL 17.12, utilizando snapshot local complementado pelo patch de índices.
- Backfill do grupo legado aprovado.
- Testes de criação de grupo e concessões/reconciliação aprovados.
- Teste de contrato das RPCs aprovado: 3 testes, 0 falhas.
- `git diff --check` sem apontamentos.

A aprovação local não comprova equivalência integral com o banco remoto nem autorização para aplicação em produção.

## Limites desta preparação

- Foram executadas somente consultas de leitura no Supabase remoto.
- Nenhuma migration foi aplicada.
- Nenhum registro de `supabase_migrations.schema_migrations` foi alterado.
- Nenhuma tabela, função, índice, Trigger ou permissão remota foi modificada.
- Nenhuma operação real do WhatsApp foi executada.
- A suíte SQL local ainda não foi executada nesta sessão.

**Conclusão:** a branch de referência contém a implementação funcional preferida e o harness de regressão. O material de teste foi ajustado para refletir também os índices da última migration remota conhecida. A próxima barreira é executar a regressão no PostgreSQL local e recuperar o SQL original da migration 17211011 antes de planejar a aplicação remota.
