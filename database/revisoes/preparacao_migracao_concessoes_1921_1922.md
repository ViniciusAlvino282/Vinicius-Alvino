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

A consulta em 2026-11-17 encontrou 29 migrations registradas. A mais recente é `20261117211011 — indices_para_fks_sem_cobertura`.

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

## Teste concorrente remoto

Em 2026-11-17 foi executado um teste concorrente no Supabase remoto usando a operação mock `aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa1` e dois workers distintos.

- Worker A iniciou uma transação, adquiriu o advisory lock da combinação aluno/grupo e manteve o lock por três segundos antes de chamar `reivindicar_inclusao_especifica_grupo_whatsapp`.
- Worker B chamou a mesma RPC enquanto o lock estava retido.
- Worker A recebeu a operação e um lease token.
- Worker B recebeu resultado vazio e não reivindicou a mesma operação.
- A operação ficou temporariamente `processando`, com uma tentativa e lease pertencente ao Worker A.
- Após a validação, a operação foi restaurada para `pendente`, com zero tentativas e sem worker/lease. O grupo mock também foi restaurado para `somente_leitura`, sem JID e sem autorização.

**Resultado:** uma única reivindicação foi concedida no cenário concorrente. O teste comprova o comportamento da RPC atualmente instalada no remoto, não das novas RPCs das migrations pendentes. A chamada concorrente foi feita por duas requisições SQL independentes; não houve chamada externa ao WhatsApp.

## Estado da validação local

- Migrations `20261117220000` e `20261117235959` renomeadas sem alteração do conteúdo SQL, com hashes idênticos aos arquivos anteriores.
- Regressão SQL executada com sucesso em PostgreSQL 17.12, utilizando snapshot local complementado pelo patch de índices.
- Backfill do grupo legado aprovado.
- Testes de criação de grupo e concessões/reconciliação aprovados.
- Teste de contrato das RPCs aprovado: 3 testes, 0 falhas.
- `git diff --check` sem apontamentos.
- Concorrência da RPC de reivindicação atual no Supabase remoto: uma reivindicação vencedora e uma resposta vazia.

A aprovação local e o teste concorrente da RPC atual não comprovam o comportamento das novas funções antes de sua instalação.

## Segurança e permissões

A consulta remota confirmou que as funções atuais de ativação de matrícula, reivindicação, confirmação e reconciliação estão executáveis por `service_role`, sem execução por `anon`, `authenticated` ou `public`.

A função remota atual `registrar_renovacao_acesso` está como `SECURITY INVOKER` e a definição da migration v2 também permanece como `SECURITY INVOKER`. A ACL continua restrita a `service_role`. Não há mudança pretendida de contexto de execução nessa função.

A auditoria detalhada confirmou 12 tabelas físicas com RLS habilitado e sem policies. Dez tabelas concediam privilégios amplos a `anon` e `authenticated`, inclusive `TRUNCATE` e `MAINTAIN`; views também tinham grants amplos. A migration `20261118220000_restringe_privilegios_public.sql` remove esses grants de objetos existentes, remove EXECUTE público de funções, corrige os privilégios padrão do papel `postgres` e reafirma a ACL de `ativar_matricula_apos_pagamento()`. Não cria policies genéricas: o acesso permanece backend-only por `service_role`. O papel gerenciado `supabase_admin` tem default ACLs próprias e não é membro de `postgres`; essas ACLs não são alteradas por migration da aplicação.

## Pacote de implantação e rollback

Foi adicionado `database/tests/capturar_estado_pre_migracao_concessoes.sql`. O script é somente leitura e captura:

- definições completas, proprietários, configurações de segurança e ACLs das funções substituídas;
- definições dos Triggers e funções associadas;
- estado de RLS, ACLs e policies;
- constraints e índices das tabelas afetadas;
- snapshot dos vínculos turma/grupo e dos campos legados usados pelo backfill;
- histórico de migrations.

Executar imediatamente antes da janela de implantação e exportar todos os resultados para um artefato externo. O script não substitui um backup recuperável do banco.

### Sequência proposta

1. Confirmar backup restaurável do banco e exportar o snapshot read-only acima.
2. Executar novamente o preflight e confirmar o histórico remoto.
3. Suspender os workers que possam criar, incluir, renovar, reinserir ou remover participantes durante a janela.
4. Aplicar a migration `20261117220000_criacao_grupo_whatsapp_por_turma.sql`.
5. Validar tabela de criação, backfill, índice parcial, RPCs, ACLs e RLS.
6. Aplicar a migration `20261117235959_concessoes_confirmacao_reconciliacao_v2.sql`.
7. Validar coluna/FK/índice `pagamentos.grupo_id`, corpos das RPCs substituídas, Trigger de pagamentos, ACLs e RLS.
8. Executar testes SQL transacionais com fixtures controladas e verificar os resultados.
9. Liberar os workers primeiro em SIMULACAO; só habilitar operações externas após validação específica do WhatsApp e uso de sessão/número dedicado.

### Estratégia de rollback

- Interromper os workers e impedir novas operações externas antes de qualquer reversão.
- Não apagar manualmente linhas de `supabase_migrations.schema_migrations` nem editar migrations já aplicadas.
- Restaurar as definições anteriores das funções substituídas usando o snapshot capturado antes da implantação, incluindo owner, `SECURITY DEFINER/INVOKER`, `search_path` e ACLs.
- Verificar e restaurar o Trigger de pagamentos conforme a definição capturada.
- Antes de remover `operacoes_criacao_grupo_whatsapp` ou `pagamentos.grupo_id`, exportar e reconciliar todos os registros criados após a implantação. Se houver dados dependentes, manter os objetos aditivos até que a recuperação esteja concluída.
- Restaurar os vínculos `turmas_grupos_whatsapp` a partir do snapshot anterior se o backfill precisar ser desfeito; não presumir que um `DROP` reverte alterações de dados.
- Preferir uma migration corretiva para frente, mantendo o histórico íntegro. A remoção física dos objetos novos só deve ocorrer após backup, validação de dependências e autorização específica.

O rollback não deve ser tratado como um único `DROP`: as migrations substituem funções e fazem backfill, além de criar objetos. A restauração exige preservar dados novos e repor as definições anteriores.

## Pendências antes de aplicar no remoto

1. Arquivar o SQL original da migration remota `20261117211011`, caso seja recuperado de outro clone/backup. O patch de índices continua sendo apenas reconstrução para testes.
2. Executar concorrência com dois workers independentes no ambiente local sobre as novas RPCs das migrations pendentes; o teste remoto acima cobre somente a RPC já instalada.
3. Executar contrato dos workers em modo SIMULACAO e revisar os sete pontos de integração das RPCs de criação.
4. Executar e exportar o snapshot pré-migração e confirmar backup restaurável.
5. Obter autorização explícita antes de aplicar qualquer DDL/migration no Supabase remoto.

## Limites desta preparação

- Nenhuma migration foi aplicada.
- Nenhum registro de `supabase_migrations.schema_migrations` foi alterado.
- O teste concorrente realizou DML temporário somente em registros mock e restaurou os valores anteriores; nenhuma alteração persistente foi deixada pelo teste.
- Nenhuma tabela, função, índice, Trigger ou permissão remota foi modificada.
- Nenhuma operação real do WhatsApp foi executada.
- O script de captura pré-migração foi adicionado ao repositório, mas ainda deve ser executado/exportado imediatamente antes da janela de implantação.

**Conclusão:** a preparação local está aprovada e a concorrência da RPC atual foi validada no remoto. O pacote documental e o script de captura pré-migração estão preparados. Ainda faltam o teste concorrente das novas RPCs em ambiente local, o snapshot/backup pré-implantação e a autorização explícita para aplicar as duas migrations remotas.


## Revisão complementar de privilégios — 2026-11-17

A branch `codex/revisao-seguranca-acl` adiciona a migration de hardening `20261118220000_restringe_privilegios_public.sql` e o teste `assert_privilegios_publicos_restritos.sql`.

A migration revoga privilégios de `PUBLIC`, `anon` e `authenticated` em tabelas/views, sequências e funções do schema `public`, sem remover grants de `service_role`. Ajusta os default privileges de objetos criados por `postgres`. A configuração padrão do papel gerenciado `supabase_admin` foi identificada, mas não é modificada porque o executor normal de migrations `postgres` não é membro desse papel; não conceder membership apenas para contornar essa limitação.

O runner local passa a executar a migration e o teste de ACL após as duas migrations funcionais. O workflow de CI passa a executar Node.js tests, worker isolado e regressão SQL em PostgreSQL 17.

A execução de CI ainda precisa ser observada após o push. Nenhuma migration ou alteração de ACL foi aplicada ao Supabase remoto.
