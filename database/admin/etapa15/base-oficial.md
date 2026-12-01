# Base oficial de migrations do Magika CRM

## Adoção e ressalva

O catálogo estrutural de 01/12/2026 passa a ser o ponto de partida oficial para reconstrução local e homologação de novas migrations. A Etapa 15 recebe aceite técnico nesse recorte. O aceite cobre a restauração do catálogo, a sequência incremental selecionada e os testes registrados.

O histórico contém 58 migrations recuperadas e verificadas. A execução desde a origem parou em `20261115000058` devido à ausência de `public.operacoes_grupo_whatsapp` na base reconstruída até aquele ponto. A origem dessa dependência permanece sem comprovação. O snapshot de 17/11 já contém alterações posteriores e o painel do Supabase não apresentou backup histórico disponível. As versões antigas e seus registros permanecem preservados para auditoria. A adoção da base não equivale à comprovação da sequência histórica integral.

## Referência versionada

| Item | Referência |
| --- | --- |
| Catálogo estrutural | [Arquivos e escopo da extração](../catalogo-crm-20261201/README.md) no commit `5fb3ece34786cb80ff24c828395738716570cc20`, árvore Git `6e0cb8c1d399b65bd0986863731832291218df70` |
| Restauração e verificação | [Executor local](../../tests/run_catalogo_crm_etapa14.mjs), PostgreSQL 17 e fixtures de Auth |
| Comparação e evidências | [Matriz das 45 migrations e ensaios por omissão](avaliacao-catalogo.json) |
| Fronteira do catálogo | Schemas `public` e `magika_private`, campos exportados, sem dados de negócio. Auth e os papéis da plataforma foram representados localmente. |

Para novas propostas, reconstruir a base com o executor local, confirmar a equivalência nos campos exportados e testar a proposta como alteração incremental. Gerar evidência de catálogo e de comportamento. Se a referência oficial mudar, registrar o novo commit, a origem e as diferenças em uma revisão versionada.

## Ordem candidata validada

| Ordem | Versão de referência | Mudança |
| --- | --- | --- |
| 1 | `20261120120000` | Bloqueio de reentrada no início da criação. |
| 2 | `20261120121000` | Tabela, rotinas e trigger de criação com múltiplos participantes. |
| 3 | `20261126120000` | Fuso e validações da renovação vinculada ao grupo contratado. |
| 4 | `20261126121000` | Reserva individual e múltipla sem exposição do token a quem não adquiriu a reserva. |

Cinco arquivos de verificação passaram nessa sequência, além dos contratos do CRM e da checagem de RLS e privilégios da tabela adicional. A regressão do snapshot legado executou 63 arquivos SQL. A suíte JavaScript teve 183 aprovações, zero falhas e dois testes opcionais pulados. A sequência é candidata a uma implantação futura. As quatro versões acima referenciam os arquivos homologados no laboratório.

## Plano para uma eventual implantação

1. Conferir o catálogo vigente em leitura e comparar definições, assinaturas, owners, grants, RLS, constraints e triggers dos objetos afetados, incluindo a relação canônica entre turmas e grupos. Se o alvo divergir da base documentada, identificar o que já existe e recalcular o delta.
2. Preparar migrations novas e incrementais para o delta aprovado, com versões posteriores às do alvo, seguindo a ordem de dependências da tabela. Registrar os checksums e as pré-condições de cada etapa. Manter o histórico antigo pelo fluxo normal de versionamento.
3. Ensaiar aplicação, interrupção entre etapas e reversão sobre uma cópia isolada representativa do alvo. Preservar as fronteiras de transação de cada arquivo. Validar catálogo, ACLs, RLS, criação, concessões e concorrência com fixtures. Os contratos que dependerem dos serviços reais da plataforma exigem validação específica em ambiente autorizado.
4. Para uma implantação separadamente autorizada, capturar uma cópia recuperável do alvo e comprovar a restauração antes da janela. Pausar consumidores das filas afetadas, conferir leases e operações pendentes, registrar o estado inicial e aplicar em ordem com parada no primeiro erro. Confirmar catálogo e testes após cada etapa comprometida. Retomar consumidores somente após validar o estado. Manter `INTEGRACAO` bloqueada.

## Reversão planejada

- **Erro antes do commit da etapa.** Encerrar a transação com rollback, confirmar o catálogo e registrar a última etapa comprometida. Manter consumidores pausados enquanto o estado é conferido. Evitar uma reaplicação automática da sequência completa.
- **Após commit, antes de uso dos novos objetos.** Preparar uma migration compensatória com o catálogo capturado imediatamente antes da janela. A ordem inversa restaura as rotinas de reserva, as rotinas de renovação e seus privilégios, remove o helper de fuso após verificar dependências, retira trigger, rotinas e tabela de criação múltipla se a tabela estiver vazia e sem dependências externas, e restaura a rotina de início de criação. Verificar novamente grants, RLS e filas. O catálogo versionado de 01/12 é referência de teste. As definições capturadas do alvo governam a reversão.
- **Após gravações ou consumo das operações.** Preservar as linhas e reconciliar operações, reservas e pagamentos antes de qualquer compensação. Preferir correção incremental que conserve os registros criados. Se for necessária recuperação de backup, restaurar primeiro em instância isolada, medir perdas desde a cópia e revisar a reconciliação antes de uma decisão sobre troca do ambiente.

## Evidência do ensaio de implantação e reversão

O ensaio usou PostgreSQL descartável reconstituído do catálogo oficial, com dados sintéticos. A [evidência](evidencia-reversao.json) registra os hashes dos dumps de esquema e dados e a ordem executada.

- A primeira migration foi comprometida. Uma falha induzida antes do commit da segunda interrompeu a sessão, e os hashes continuaram iguais aos do estado após a primeira. A retomada começou na segunda migration e terminou com os cinco arquivos de verificação aprovados.
- Antes de gravar participantes, a compensação desfez o delta e recuperou os hashes iniciais de esquema e dados. Em outra cópia, a mesma compensação recusou a reversão após a gravação de um participante sintético. Os hashes dessa cópia permaneceram iguais aos de antes da tentativa.
- A cópia de segurança gerada antes da primeira migration foi restaurada separadamente. Os hashes de esquema e dados também coincidiram com os originais.

```powershell
node database/tests/run_catalogo_crm_etapa14.mjs --ensaiar-reversao database/admin/etapa15/evidencia-reversao.json
```

Antes de qualquer implantação, ainda é necessário comparar o ambiente vigente com a base, confirmar a recuperabilidade do backup desse ambiente e ensaiar o delta efetivo caso haja divergência. A compensação após uso real exige reconciliação dos registros. A comprovação da sequência histórica integral continua condicionada à recuperação da base anterior a `20261115000058`.

A `main`, o Supabase remoto e seu histórico permanecem preservados. Nenhum teste utilizou WhatsApp real. `INTEGRACAO` continua bloqueada.
