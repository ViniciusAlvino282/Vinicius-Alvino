# Fechamento dos portões M08

**NO-GO.** Revisão de 05/12/2026. A preparação usa o backend `e847bee`, o Appsmith `989f5f3` e o [manifesto canônico](manifesto-pacote-m08.json). O SQL gerado tem SHA-256 `6aa8c7ac39851c5e2b7cd463baf29cda43ae27e5fa60f1adc3005e72a3d7bbe6`. A revisão não altera o pacote.

## G03 — Coleta via Session Pooler concluída; revisão independente pendente

O projeto `zdxrznerbxxdxdhlhmle` está ativo. O conector autenticado confirmou PostgreSQL 17.11, banco `postgres`, TLS interno e `REPEATABLE READ READ ONLY`. A [evidência anterior](evidencia-preflight-m08.json) mantém a comparação independente de nove conjuntos estruturais, 2.537 registros de privilégios efetivos e sete corpos de funções públicas críticas com seus proprietários. Na leitura desta rodada, o histórico de 58 versões tinha os mesmos nomes, versões e digests normalizados da referência versionada. A consulta de criação de grupos encontrou zero ocorrências ambíguas e zero operações ativas em estados que exigiriam titularidade na base. Os metadados de vínculo, titularidade e hook H1 estão ausentes, como esperado antes de H1.

O preflight direto anterior, com CA existente, retornou `ERR_ASSERTION` por ausência de `MAGIKA_DB_PASSWORD`. `MAGIKA_PREFLIGHT_REFERENCIA` também não estava configurada. A referência operacional deve ser aprovada independentemente e conter:

A coleta autenticada via Session Pooler das 10:07:19 UTC foi reportada como concluída, com TLS do endpoint, PostgreSQL 17.11, identidade, transação somente leitura, equivalência estrutural, comparação de privilégios, 58 versões históricas, 39 versões candidatas, pacote de 51 etapas e resumo da fila/cron. O resultado declarado é `AGUARDANDO_REVISAO_INDEPENDENTE`. O log integral dessa sessão não está entre os artefatos acessíveis nesta revisão; por isso, esses campos ainda não foram conferidos contra a referência e G03 permanece pendente. O método via Pooler é admissível para G03 após revisão independente, com a limitação do TLS proxy-backend registrada abaixo.

- A lista ordenada de `version` e `name` do [histórico independente](digests-migrations-remotas.json). A comparação do catálogo e privilégios continua usando os artefatos versionados da Etapa 15.
- As 39 versões extraídas, em ordem, das entradas `database/migrations` do manifesto de 51 etapas. Registrar no parecer de revisão também o SHA-256 integral do pacote e as 12 etapas sem timestamp.
- Os hashes revisados de schemas, papéis, memberships, objetos, políticas, dependências, migrations e cron. Confrontar o log de coleta com o histórico, catálogo, privilégios e os metadados operacionais aprovados; não sobrescrever a referência esperada. A coleta retorna estado de revisão pendente; o arquivo integral recebido e a revisão assinada devem ser preservados junto ao pacote de evidências.

Em estação autorizada, executar `executar-preflight.ps1 -CaFile <CA> -M08 -Coletar` quando necessário. Se o endpoint direto estiver inacessível, adicionar `-Conexao SessionPooler`. O pooler autentica seu certificado e hostname; o PostgreSQL informa TLS ativo, mas essa rota não comprova validação do certificado no enlace proxy-backend. Uma coleta completa retorna código 2 e `AGUARDANDO_REVISAO_INDEPENDENTE`; falha efetiva retorna código 1. A revisão pode admitir essa rota para G03 se conferir o log bruto, os hashes/migrations e a referência aprovada, documentar a limitação TLS e confirmar o vínculo de projeto/usuário, identidade, estrutura e privilégios. Depois da revisão, definir `MAGIKA_PREFLIGHT_REFERENCIA` para o arquivo aprovado e executar `executar-preflight.ps1 -CaFile <CA> -M08 -Conexao SessionPooler`; sem arquivo existente, a comparação via pooler é bloqueada. Esperar `COMPATIVEL_COM_REFERENCIA`, verificação estrutural e de privilégios e `autorizado:false`. A autorização operacional é independente.

## G04 — Consumidores parcialmente identificados

| Consumidor | Evidência do destino | Condição para corte |
|---|---|---|
| Appsmith publicado | A API pública de visualização retornou o Dashboard. HTML, CSS e JS do `Custom1`, compilados e de origem, coincidem com o commit `7369b2c0273b795b6b05ca3b1079da21ab912074` em 159 revisões comparadas. SHA-256 do objeto normalizado `556d74cbd6c5b936aca52ad1ad73c2356255871598b29ea450731a8bcb631468`. O widget não contém o evento de gerenciamento nem a consulta operacional M08. A API de coleções publicadas retornou também `ConfigPainel`, `PainelSeguro` e `AuthMagika` com os mesmos corpos do commit `7369b2c`. `ConfigPainel` e `PainelSeguro` divergem da branch de trabalho. A API mostrou 46 ações e cinco coleções. O conjunto identifica a revisão dos componentes comparados, sem atribuir um SHA ao deploy inteiro. | Obter revisão/manifesto do deploy e confirmar o datasource e os dois perfis. Preparar publicação autorizada e homologação da branch M08 depois de liberar o backend. |
| Worker legado de notificações | As cinco RPCs operacionais ainda concedem execução a `service_role` e recusam `authenticated`. `pg_stat_statements` registrou duas chamadas a `reivindicar_notificacoes` e uma a `marcar_notificacao_com_falha` por `service_role`. Esses contadores são cumulativos. A inspeção da estação não encontrou processos Node correspondentes. | Identificar host, processo/serviço, SHA ou digest do binário, modo de execução, bot e sessão. Atribuir o uso privilegiado antes de restringir ou substituir o consumidor. |
| Workers H1 e identidade | Vínculos e titulares operacionais ausentes no destino. GoTrue/PostgREST com identidade dedicada já validado em laboratório. H1 exige usuário autenticado, chave publicável e vínculo de worker, finalidade, bot e sessão, com validade e revogação. | Obter evidência dos executores de notificações, inclusão, remoção e criação, incluindo vínculo e host. Conferir a transição dos consumidores legados e a entrega dos fluxos manuais, vencidos e de renovação. |
| Auth Hook | `integracao_privada.custom_access_token_hook(jsonb)` não existe no destino. A consulta de configuração gerenciada em leitura retornou 401 sem credencial da Management API. Isso deixa em aberto a configuração de outro hook. | Conferir no painel ou por GET autorizado os campos de habilitação e destino do hook atual. Depois da autorização, aprovar o hook H1 e o grant a `supabase_auth_admin`. Validar emissão/renovação de tokens para CRM, integração e executores sobre a configuração efetiva. |
| Cron PostgreSQL | Job 1 ativo, `0 11 * * *` GMT, execução como `postgres` e referência a `gerar_notificacoes_automaticas()`. Sete execuções bem-sucedidas nos últimos sete dias no recorte. | Confirmar cadência e janela de mudança; preservar gerador legado no modo inicial. |
| Edge Functions e integrações externas | O inventário da plataforma devolveu zero Edge Functions. Nos logs de 24h, `crm_marcos_notificacao_listar` recebeu um `OPTIONS 200` e onze `POST 404`. O preflight CORS não demonstra existência da RPC. O widget publicado não contém esse evento, e os logs agregados não atribuem os POSTs. | Identificar a origem dos POSTs e os consumidores externos, incluindo REST, agendadores fora do PostgreSQL e quaisquer usos remanescentes de `service_role`. Preservar a distinção entre atividade observada e implantação identificada. |

[Configuração atual do Auth no Management API](https://supabase.com/docs/reference/api/v1-get-auth-service-config) · [Requisitos de Auth Hooks](https://supabase.com/docs/guides/auth/auth-hooks)

## Registro do histórico Supabase

O catálogo remoto tem **58 versões**, todas coincidentes com `digests-migrations-remotas.json` após normalização de LF e espaços externos. A reconciliação histórica preserva os sete equivalentes textuais com nomes/timestamps distintos e os dois homônimos divergentes já documentados. As **39 versões numeradas do pacote** não coincidem por timestamp com nenhuma versão remota. Isso não concede aprovação semântico-estrutural item a item. Os 58 registros existentes ficam preservados.

Tomar o manifesto como ordem de aplicação e como normalização UTF-8/LF, sem executar a pasta inteira por ordenação de nomes. As 12 etapas sem timestamp não recebem identificadores fictícios. Registrar no diário de implantação as duas verificações e as dez peças de composição/segurança sem timestamp, com ordem, hash, evidência pós-aplicação e associação ao pacote. Manter o pacote e o diário juntos. Um futuro fluxo de replay automático precisa de baseline reproduzível abrangendo essas peças; o histórico de CLI sozinho não o fornece.

Os comandos abaixo ficam preparados. Nenhum foi executado contra o destino. Antes da janela, conferir a sintaxe com `supabase migration list --help` e `supabase migration repair --help` na versão CLI homologada. Usar a estação isolada e a ligação verificada ao projeto. Após o commit autorizado e o pós-check do catálogo, montar a cópia de trabalho controlada com os arquivos numerados exatos em `supabase/migrations`, mantendo conteúdo SHA-256 e ledger dos componentes. Conferir que o CLI carrega os nomes e statements esperados na versão homologada. Bloquear reaplicadores durante todo o corte.

```powershell
$ref = 'zdxrznerbxxdxdhlhmle'
$m = Get-Content -Raw -LiteralPath '<manifesto-aprovado-e-verificado>' | ConvertFrom-Json
if ($m.sha256 -ne '6aa8c7ac39851c5e2b7cd463baf29cda43ae27e5fa60f1adc3005e72a3d7bbe6') { throw 'Pacote divergente' }
$versoes = @($m.migrations | ForEach-Object {
  if ($_.path -match '^database/migrations/(\d{14})_') { $Matches[1] }
})
if ($versoes.Count -ne 39 -or @($versoes | Sort-Object -Unique).Count -ne 39) { throw 'Versões divergentes' }
supabase migration list "--remote=$ref"
# Somente após aplicação autorizada e verificação estrutural concluídas.
# Confirmar manualmente o alvo e a lista antes de responder ao CLI.
supabase migration repair @versoes --status applied "--remote=$ref"
supabase migration list "--remote=$ref"
```

Após registrar, comparar as 39 novas versões no ledger, verificar que as 58 anteriores mantêm os digests e confrontar os checks de objetos, proprietários, ACLs, RLS, contratos e estado `legado`. Se o registro do commit falhar ou ficar parcial, conservar o bloqueio de reaplicação, confrontar catálogo e ledger e reparar apenas as versões comprovadamente faltantes. `repair --status applied` ajusta só o registro. A pausa M08 conserva os registros já aplicados. Reservar `repair --status reverted` a erro comprovado de ledger ou reversão estrutural integral verificada e autorizada, com a lista exata aprovada. Após restauração, reconciliar os históricos do snapshot e do delta antes de reabrir o fluxo. [Procedimento oficial de migrations](https://supabase.com/docs/guides/deployment/database-migrations)

## Sequência autorizável e portões

1. Fechar G03/G04 e confirmar a variante de aplicação, a revisão formal e a versão publicada. Fixar hashes e responsáveis.
2. Na janela aprovada, criar imediatamente o backup do destino e verificar sua integridade. Atualizar inventários de filas, leases, resultados indeterminados, cron e identidades.
3. Executar somente a variante específica do destino e aprovada, na ordem do manifesto. Conferir pós-estado e registrar a trilha das migrations. Manter geração legada.
4. Validar autenticação, consumidores e Appsmith publicado sob autorização correspondente. Atualizar novamente o inventário de corte e pedir autorização própria para ativar.

| Portão | Situação |
|---|---|
| G01 | Manifesto, ordem e procedimento de ledger preparados. |
| G02 | Identidade do projeto confirmada via conector. |
| G03 | Bloqueado por credencial direta e referência operacional ainda indisponíveis. |
| G04 | Parcial. Widget publicado identificado, cron confirmado e uso de `service_role` observado. Identidades, hosts, hook gerenciado e origem dos POSTs M08 ainda em aberto. |
| G05 | Inventário anterior aceito como recorte. Atualizar antes do corte. |
| G06 | Classificação anterior aceita como recorte. Atualizar antes do corte. |
| G07 | Recuperação ensaiada. Backup do destino imediatamente antes da implantação autorizada. |
| G08 | Pacote de 51 etapas aprovado em laboratório e íntegro. |
| G09 | Roteiro pronto. Homologação da versão publicada M08 pendente. |
| G10 | Autorização operacional pendente. |
