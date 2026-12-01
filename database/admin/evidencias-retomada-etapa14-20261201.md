# Evidências da retomada da Etapa 14 — 01/12/2026

Base `349becb4e66d85aa9a944d450a937df1979c25b1`, igual à ponta remota consultada de `codex/continuidade-etapa14`. Árvore inicial limpa. Windows, Node 26.13.1, npm 11.20.0 e PostgreSQL local 17.12. Nenhuma operação no WhatsApp real, no Supabase remoto ou no modo INTEGRACAO operacional. As evidências anteriores de IPC bilateral e somente leitura foram preservadas.

| Verificação | Resultado observado |
| --- | --- |
| `npm ci` e `npm audit --package-lock-only --audit-level=high` | Ambos concluíram com zero vulnerabilidades reportadas. |
| Suíte inicial | 185 testes, 176 passaram, 7 falharam e 2 opt-in foram pulados. O tratamento genérico ocultava os diagnósticos fixos do worker de criação. |
| Reexecução dirigida | 20 passaram, inclusive os 7 afetados, os dois testes Windows definidos no workflow e os sete cenários dos três arquivos de transporte. |
| Suíte final após as correções | 185 testes, 183 passaram, 0 falharam e 2 opt-in foram pulados. |
| Concorrência de renovação | 1 teste opt-in passou fora da suíte, nas duas ordens de aquisição previstas. PostgreSQL real em contêiner descartável publicado apenas em loopback. Zero sessões residuais e contêiner removido. |
| GitHub Actions | O endpoint de runs de push respondeu 404 na consulta sem autenticação. Os testes Windows passaram localmente com Node 26. O workflow usa Node 22 e sua execução hospedada permanece sem confirmação. |

## Correções

O worker de criação voltou a emitir apenas os diagnósticos dos erros de configuração que ele próprio constrói. Falhas externas continuam com mensagem genérica. No worker de notificações, os erros brutos foram substituídos por mensagens fixas nos logs e nas transições que gravam `p_erro`. Os estados de falha e de envio indeterminado mantêm os mesmos fluxos. A suíte final passou, mas ela não confirma o comportamento do worker de notificações com um serviço externo real.

## Ensaio persistente

Rodei uma cópia temporária do harness anterior, ajustando a branch esperada e adicionando o bootstrap de Auth sintético depois que a primeira tentativa falhou por ausência do schema `auth`. Com PostgreSQL real e transporte simulado, o harness registrou 9 cenários aprovados e 7 falhas. Passaram os sete cenários de criação, incluindo perda de resposta SQL e reinício com um único grupo e um único efeito externo, além da interrupção após confirmação de inclusão e de remoção.

Em seis cenários de inclusão e remoção, o harness confirmou a operação quando esperava ausência de nova reivindicação. O harness antigo chama as RPCs de reivindicação e confirmação diretamente e simula a ação externa sem registrar o início da mutação. Esses resultados não comprovam o comportamento do fluxo atual. O cenário de sessão esperava um bloqueio órfão após a morte do processo. A implementação atual mantém o arquivo de protocolo no disco e libera o bloqueio nativo ao fechar o handle, o que explica a reabertura observada. A consulta final constatou zero outras sessões no banco do ensaio. A ausência de processos e listeners residuais não foi atestada integralmente.

## Pendências de aceite

- Os clones operacionais inspecionados não tinham `magika_private.usuarios_perfis` nem a RPC administrativa original. O laboratório local de restauração tinha pagamentos, mas também não tinha a tabela de perfis. A regressão SQL comercial, a concorrência administrativa com três identidades e a medição representativa dos índices exigem uma cópia descartável com o schema CRM correspondente. As propostas não foram aplicadas a essas bases incompletas.
- No laboratório local de restauração, a consulta contou um pagamento aprovado sem matrícula e zero aprovados sem `pago_em`. A rodada anterior registrou dois e um, respectivamente. As bases têm resultados diferentes e nenhuma data nem vínculo foi alterado.
- A pasta temporária cujo nome referencia o export do Appsmith não continha arquivos. O repositório contém o plano de migração, mas não os widgets e consultas. O inventário, a troca de JDBC por RPC, a paridade por perfil e o logout seguem pendentes. O datasource foi preservado.
- O ensaio persistente de inclusão e remoção precisa executar o fluxo atual com registro de início da mutação e reconciliação. A confirmação alojada no GitHub Actions e o reparo do histórico de migrations também permanecem pendentes. INTEGRACAO segue bloqueada.

## Continuação da homologação

Validação executada no Windows com Node 26.13.1 e PostgreSQL 17.12. A base da rodada foi `349becb4e66d85aa9a944d450a937df1979c25b1`. As evidências anteriores de IPC bilateral, transporte somente leitura e concorrência de renovação continuam válidas no escopo original.

### Mutação persistente e bloqueio de sessão

O comando `node database/tests/run_mutacoes_persistentes_etapa14.mjs` inicia os pontos de entrada reais de inclusão e remoção em subprocessos. O loader dirige as consultas e RPCs para PostgreSQL descartável com o papel `service_role`, e o socket simulado mantém a observação e a contagem dos efeitos através dos reinícios. O banco fica num contêiner sem interface externa nem publicação de porta. O processo de teste interrompe o worker em checkpoints observáveis e usa a RPC real de reconciliação, com consulta sintética vinculada à operação, identidade e grupo.

| Interrupção | Inclusão | Remoção | Chamadas e efeitos por operação |
| --- | --- | --- | --- |
| Após a reserva, antes de qualquer chamada externa | Concluída depois da expiração e retomada | Concluída depois da expiração e retomada | 1 chamada, 1 efeito |
| Durante a chamada, antes do efeito | Indeterminada, sem repetição | Indeterminada, sem repetição | 1 chamada, 0 efeitos |
| Após o efeito, com a resposta perdida | Indeterminada, sem repetir o efeito | Indeterminada, sem repetir o efeito | 1 chamada, 1 efeito |
| Com retorno registrado, antes da confirmação | Concluída por reconciliação idempotente | Concluída por reconciliação idempotente | 1 chamada, 1 efeito |

Os seis cenários originais foram reexecutados e os dois com retorno registrado foram acrescentados. A expectativa de ausência de repetição permanece quando existe marcador de início. Na reserva pura, o banco não permite nova reivindicação enquanto o lease está vigente e permite uma única execução quando ele expira, conforme o contrato também testado na regressão SQL. Nos cenários com retorno perdido, uma observação isolada não libera a operação quando o término externo segue sem confirmação.

O teste nativo de sessão verifica a exclusão entre processos vivos, o encerramento dos canais IPC e a recuperação por um único titular após morte abrupta. O conteúdo do arquivo de protocolo persiste após morte e liberação normal. Os arquivos legados e corrompidos continuam sujeitos a rejeição e preservação. O harness verifica PID inexistente, fechamento de stdout, stderr e IPC, zero outras sessões no banco do ensaio e remoção do contêiner descartável.

### CRM e índices

As migrations versionadas reconstroem o schema dos workers. A busca no histórico Git, na branch de fundação, nos arquivos de auditoria e nas cópias somente leitura dos volumes dos dois Supabase locais parados não encontrou as definições originais do catálogo CRM. O laboratório de restauração também não tinha `magika_private.usuarios_perfis`. A homologação completa requer um export somente DDL dos schemas CRM, com ACLs, políticas, funções e defaults, sem dados ou credenciais.

`node database/tests/run_contratos_crm_etapa14.mjs` isola as quatro propostas num PostgreSQL descartável com as dependências CRM sintéticas declaradas no próprio harness. Passaram a atualização administrativa e sua auditoria, a rejeição do operador e do usuário inativo, a negativa para autoalteração, as RPCs comerciais para admin e operador, a paginação, os limites do mês em São Paulo e a exclusão de pagamentos fora do mês, estornados, em moeda diferente e sem `pago_em`. A fixture de pagamento sem data permaneceu intacta. A concorrência com três atores verificou espera, SQLSTATE 42501, perfil do alvo inalterado e uma única linha de auditoria. Não houve sessões residuais. A ACL exercitada cobre as quatro assinaturas privadas representadas por stubs e os defaults de tabelas e sequências de `postgres`. A ACL original da RPC administrativa, os wrappers reais, os defaults de `supabase_admin` e o catálogo completo ainda precisam do export original.

`node database/tests/run_indices_fk_etapa14.cjs` avaliou os 18 candidatos com 100 mil linhas por tabela sintética, um dom?nio de 10 mil chaves por coluna e 20% de nulos. Todas as buscas seletivas passaram de Seq Scan a Bitmap Heap Scan. A soma dos blocos lidos ou encontrados em cache passou de 127.554 a 216. O lote de 10 mil inserções por tabela produziu 20.540.632 bytes de WAL sem os índices e 40.662.998 com eles. São medidas em tabelas reduzidas, sem as demais constraints, índices, triggers e estatísticas do CRM. A aceitação para produção depende de medir seletividade e custo de escrita no schema completo.

### Reconciliação offline das migrations

Manter o inventário de versões de `auditoria-continuidade-20261201.md` e o diff de `divergencias-migrations-20261201.md` como entradas da reconciliação. As sete correspondências textuais já registradas admitem uma proposta de alinhamento de versões, desde que uma nova comparação com os DDLs originais confirme também ACL, políticas e dependências. Os pares divergentes ficam separados:

| Arquivo local | Registro remoto documentado | Decisão pendente |
| --- | --- | --- |
| `20261117220000_criacao_grupo_whatsapp_por_turma.sql` | `20261119224344` | Verificar reativação de vínculo preexistente versus preservação no conflito. |
| `20261117235959_concessoes_confirmacao_reconciliacao_v2.sql` | `20261119224350` | Verificar vínculo canônico por turma/grupo, restrições de pagamento e comportamento de reconciliação. |

Em dois bancos descartáveis, restaurar a mesma base apenas de schema e aplicar, em cada um, uma das sequências conhecidas. Comparar os DDLs finais normalizados, `pg_get_functiondef`, ACLs, índices e políticas. Rodar os cenários de vínculo preexistente, grupo compartilhado, idempotência, concessão e reconciliação. Se sobrar diferença funcional, preparar uma migration aditiva com a decisão explícita e o teste correspondente. Sem os scripts originais remotos, o replay comparativo ainda não é reproduzível. Nenhum reparo ou mutação do histórico remoto foi executado.

### Regressão e CI

A regressão SQL local chegou até `cleanup_legacy_grupo.sql`. A primeira execução revelou que a fixture de primeira concessão compensatória usava 30 dias para uma turma iniciada havia 30 dias. A fixture agora representa uma concessão vigente, com duração de 60 dias e PNs distintos, mantendo a expectativa de reutilização. A suíte JS registrou 183 aprovados e dois opt-in pulados. A concorrência administrativa passou separadamente nesta rodada e a de renovação passou na rodada anterior. A auditoria npm voltou a reportar zero vulnerabilidades.

O conector autenticado do GitHub retornou lista vazia de runs de pull request para a ponta anterior. Essa operação filtra runs de PR e não consulta pushes. A consulta web anterior sem autenticação retornou 404. A revisão automática recusou a tentativa de reutilizar a credencial do Git Credential Manager para consultar a API. A confirmação de runs de push depende de uma sessão GitHub que exponha Actions ou de um identificador de run acessível ao conector.

A última execução dos ensaios persistentes e da sessão nativa passou. A comparação Windows antes/depois apontou zero novos processos do harness, listeners TCP e pipes com identificação Magika/Node IPC. O contêiner efêmero foi removido e os dois PostgreSQL preexistentes ficaram fora dessa contagem. A ferramenta de navegador não iniciou devido ao erro de inicialização do sandbox Windows.
