# Reconciliação do histórico de migrations

**Projeto Supabase:** `zdxrznerbxxdxdhlhmle`  
**Branch analisada:** `codex/auditoria-correcoes-iniciais`  
**Data da auditoria:** 2026-11-17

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

## Migrations locais ainda pendentes no banco

- `20261119210000_criacao_grupo_whatsapp_por_turma.sql`
- `20261119220000_concessoes_confirmacao_reconciliacao_v2.sql`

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

A leitura do histórico remoto confirmou 27 registros de migrations, incluindo os sete nomes lógicos relacionados na tabela anterior. A ordem e os identificadores remotos são preservados; os prefixos dos arquivos locais não devem ser usados para inferir a versão remota.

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

1. `20261119210000_criacao_grupo_whatsapp_por_turma.sql`: o backfill agora reativa um vínculo histórico correspondente quando o grupo legado continua ativo, atualizando `updated_at`. A verificação de conflitos continua bloqueando mais de um vínculo ativo por turma.
2. `20261119220000_concessoes_confirmacao_reconciliacao_v2.sql`:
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
