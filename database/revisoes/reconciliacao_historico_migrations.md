# Reconciliação do histórico de migrations

**Projeto Supabase:** `zdxrznerbxxdxdhlhmle`  
**Branch analisada:** `codex/auditoria-correcoes-iniciais`  
**Data da atualização:** 2026-11-19

## Resultado

A tabela de histórico remoto registra as migrations até `20261117015053`. Os arquivos locais correspondentes usam prefixos de versão diferentes. O banco contém os principais objetos das migrations anteriores, mas não contém os objetos das migrations locais de criação automática e consolidação final.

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

## Migrations aplicadas nesta atualização

- `20261119210000_criacao_grupo_whatsapp_por_turma.sql` — aplicada no Supabase remoto.
- `20261119220000_concessoes_confirmacao_reconciliacao_v2.sql` — aplicada no Supabase remoto.
- `20261119230000_corrige_ambiguidade_registro_renovacao.sql` — aplicada como correção incremental da RPC de renovação.

Versões registradas pelo Supabase:
- `20261119224344` — `criacao_grupo_whatsapp_por_turma`
- `20261119224350` — `concessoes_confirmacao_reconciliacao_v2`
- `20261119224550` — `corrige_ambiguidade_registro_renovacao`

As três migrations foram aplicadas após uma execução transacional de validação com ROLLBACK. O histórico remoto anterior foi preservado.

## Validação funcional executada

- `database/tests/criacao_grupo_whatsapp.sql` — executado com sucesso; fixtures revertidas por ROLLBACK.
- `database/tests/concessoes_grupos_whatsapp.sql` — executado com sucesso após alinhar as fixtures à regra de um vínculo ativo por turma; fixtures revertidas por ROLLBACK.
- Os testes exercitam concessão inicial, renovação, reinserção, concorrência entre inclusão e remoção, timeout e reconciliação.
- Nenhuma chamada real ao WhatsApp foi realizada.

## Correções encontradas durante os testes

- Corrigido o delimitador dollar-quote do bloco DO na migration de consolidação.
- Corrigido o terminador ; ausente após a função ativar_matricula_apos_pagamento.
- Corrigida a resolução ambígua de pagamento_id na RPC registrar_renovacao_acesso, preservando o nome da coluna de retorno.
- Ajustadas as fixtures de regressão para representar turmas distintas, respeitando o índice de um único grupo ativo por turma.

## Estado atual

- operacoes_criacao_grupo_whatsapp e as RPCs de criação estão presentes no banco remoto.
- RPCs de concessão, renovação, inclusão e reconciliação estão presentes.
- Histórico de migrations remoto contém 31 registros.
- O workflow do GitHub Actions executa npm test e a simulação isolada do worker; a execução do commit 04808fcfbf87e5ee24406039154d02eb250557af foi concluída com sucesso (GitHub Actions run 97).
- A branch codex/auditoria-correcoes-iniciais continua 130 commits à frente de main; não foi feito merge.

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
