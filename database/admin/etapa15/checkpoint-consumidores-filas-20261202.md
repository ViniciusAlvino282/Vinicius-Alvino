# Checkpoint 02/12/2026 — consumidores e transição legada
Estado: NÃO AUTORIZADO PARA IMPLANTAÇÃO.
## Referência
CI 46998515211: REFERENCIA_OFFLINE_COMPATIVEL, 58 migrations, 36 candidatas, 43 etapas, SHA-256 dbb034e4ddaf55a98da92b0d5e32328e384adcb28cdd4699586d4c594b428626. Criação 46998515026 success. Referência 36a7097; workflow 87de258.
## Consumidores
Appsmith master 1485312e26bf902175fe77558884b8c3016f5118; candidato 84fdc380b21f75484dffc2f2474f43654ccaddd3. Publicação efetiva e login pós-SSL não confirmados. Snapshot pg_stat_activity: dois PostgREST ociosos, pgbouncer e serviços internos, sem cliente postgres externo observado. Edge Functions: zero. Cron job 1 ativo 0 11 * * *, postgres, MD5 4133e85cdeaa466c58fb98d71399f7ab. Não equivale à ausência de consumidores externos.
## Inventário agregado somente leitura
Participação: 18 registros (5 concluídos, 1 falha, 4 indeterminados: 3 inclusão e 1 remoção; 8 pendentes: 5 inclusão e 3 remoção). Os 12 não terminais não possuem lease nem marcador; 8 pendentes nunca tentados. Notificações: 9 pendentes, todas vencidas na agenda, zero tentativas, lease e marcador; 1 aviso próximo vencimento WhatsApp, 3 vencidos WhatsApp, 1 remoção interna, 4 remoções WhatsApp. Total de 21 registros requer triagem, não reprocessamento automático.
## Critérios para ensaio descartável
Preservar 27 registros, inclusive seis concluídos/falha de participação; não inventar confirmação, titularidade ou tentativa; manter indeterminados em quarentena até reconciliação conclusiva; revalidar elegibilidade dos pendentes, autorização do grupo e período; reavaliar notificações vencidas; distinguir canal interno de WhatsApp; demonstrar idempotência e preservação de histórico após COMMIT, reversão e recuperação. Fixtures devem ser sintéticas, sem PII, sem chamadas externas. O fixture existente de recuperação cobre estados gerais, mas não comprova esta matriz legada.
## Janela futura (não executar)
Confirmar versão e chave efetiva Appsmith sem revelar segredo; testar admin/operador; inventariar e suspender workers, tarefas administrativas, cron e entradas comerciais com confirmação de drenagem; registrar checkpoint de filas e backup restaurável; validar recuperação em clone; repetir preflight direto; autorizar explicitamente variante definitiva. Não restaurar cegamente após novas escritas. Nenhuma mutação remota autorizada.

## Resultado do ensaio de transição

A execução PostgreSQL 47004537324, no checkpoint d0ff4e4, passou da unicidade do bot e falhou porque a fixture de inclusão omitia as referências comerciais obrigatórias. A correção cria matrícula e pagamento sintéticos nas inclusões e usa o tipo de concessão exigido nas remoções. O ensaio não altera constraints, permissões ou migrations candidatas.

A composição descartável exercitou as RPCs das oito pendentes. Duas fixture elegíveis receberam lease e a reivindicação repetida não ganhou outro lease. Grupo sem autorização, grupo indisponível, pagamento pendente, reinserção com período vencido, remoção com vigência ativa e concessão concorrente foram recusados. As quatro indeterminadas sem titularidade não ganharam lease ou confirmação. As cinco concluídas e a falha histórica foram mantidas como controles. Reivindicações positivas do ensaio foram revertidas antes de qualquer marcador ou chamada externa.

Nas nove notificações, o perfil de inclusão recebeu recusa de autorização. A RPC do notificador selecionou quatro avisos WhatsApp de acesso e excluiu as cinco notificações de remoção pendente, sendo uma interna e quatro WhatsApp. Um dos quatro avisos seleccionados estava ligado a período vencido. O ensaio confirmou a recusa do início com lease incorreto ou expirado e reverteu a reivindicação. A triagem dos avisos, especialmente o tratamento de obsolescência, continua portão obrigatório para retomada real.

Os 27 registros da matriz foram comparados após COMMIT, copiados em backup integral e comparados no clone restaurado, mantendo a origem intacta. Aplicação sequencial e integral, falha intermediária e reversão das definições da criação com dados pós-COMMIT foram ensaiadas separadamente pelo runner do pacote. A ordem das 43 etapas, o hash do pacote e os bloqueios permanecem os mesmos.

## Candidato incremental de proteção às notificações

A regra verifica o período e a renovação nas RPCs de reivindicação e início. Um aviso automático comprovadamente obsoleto fica em cancelada, com motivo, fase, data, estado anterior e worker em dados.obsolescencia_pos_h1. A mensagem, o erro anterior, as tentativas e o histórico de envio permanecem preservados. Mensagens manuais e renovações confirmadas conservam a elegibilidade anterior. Avisos internos e operações de integração continuam separados. A varredura processa lotes limitados e ignora leases com início persistido.

No início, o PostgreSQL usa o mesmo lock transacional aluno/grupo das rotinas de renovação que o adotam. A RPC revalida vínculo, lease e elegibilidade antes de gravar o marcador. Uma mudança após o COMMIT ainda pode ocorrer antes do envio externo. Em resposta perdida ou queda após o marcador, a recuperação preserva o resultado indeterminado e exige reconciliação. O SQL não fornece atomicidade com o WhatsApp.

- Gere o artefato com node database/admin/etapa15/gerar-candidato-pos-h1.mjs DIRETORIO_NOVO. SHA-256 do SQL 12aed39834865bb72d98b5e31edb501814d74b4243188f1aad6a54e5424c18cb. SHA-256 da etapa adicional 3d90b148fb5e0c8a98a8cac944e9a9858a8dc74d7120be7e97891702e998d5e0. A primeira instrução da transação bloqueia a aplicação e a etapa adicional tem guarda de laboratório.
- Execute a triagem com node database/admin/etapa15/triagem-filas-pos-h1.mjs FIXTURE_JSON [SHA_ANTERIOR]. Use somente a projeção sintética prevista. A saída inclui decisões, totais e impressão digital da projeção. Divergência retorna código 2. As decisões preservam as filas e não autorizam mutação.
- Execute node database/admin/etapa15/avaliar-portoes-pos-h1.mjs [EVIDENCIAS_JSON] para produzir o diagnóstico vinculado ao candidato. A entrada aceita sha256 e portoes, com status e referencia para cada portão. Evidências declaradas precisam de verificação independente. O diagnóstico desta variante sempre retorna NO-GO.
- Laboratório PostgreSQL: composição com quatro workers, transporte simulado, 27 registros legados e recuperação integral. O modo de administrador restrito verificou o bloqueio do artefato, o rollback após falha injetada e a aplicação das 44 etapas com adaptação efêmera de identidade e destino fixa ao laboratório. A etapa adicional preservou a restrição de EXECUTE da avaliação de obsolescência.
- Appsmith: master e branch H1 confirmadas nos mesmos commits do inventário anterior. A mudança conserva as assinaturas e os privilégios das RPCs de notificação. A matriz de navegador, incluindo recuperação de sessão e celular, permanece sem evidência para o candidato incremental.

Para a janela real, continuam obrigatórios o preflight direto com identidade e TLS confirmados, o inventário de consumidores, a suspensão comprovada de consumidores, entradas comerciais e Cron, a drenagem de leases, a reconciliação de casos indeterminados, a triagem atualizada com aprovação administrativa, o backup verificável e a autorização explícita. O Session Pooler continua restrito à coleta e comparação autorizadas. Use recuperação isolada para verificar dados pós-COMMIT e prefira correção progressiva quando houver novas escritas ou efeitos externos.

O executor do Appsmith local confirmou login, Central, restrições de administrador e operador, solicitação e recusa de reinício sintético, edição de bot e as 24 ações de configuração contra o backend incremental. GoTrue e PostgREST verificaram as quatro identidades dedicadas e recusaram chamadas após revogação; os quatro processos retomaram após falhas com transporte simulado. Recuperação visual de sessão e regressão em notebook e celular seguem pendentes.

No commit cb1777aa34597f3601f490bab1a4d03859c1f254, a regressão Node aprovou 298 testes, com dois condicionais ignorados e zero falhas. As cinco execuções da CI passaram: referência operacional 47014849424, assinaturas 47014849743, Windows 47014849590, criação 47014849767 e PostgreSQL 47014849342.

## Fechamento técnico pós-H1

A composição em quatro conexões PostgreSQL descartáveis verificou a renovação anterior à reserva, o lease emitido durante a renovação não confirmada, a tentativa concorrente que não ganhou outro lease e as duas ordens do lock aluno/grupo. O ensaio usa gravações sintéticas do período de renovação e observa bloqueadores com pg_blocking_pids. A RPC de início recusa lease incorreto e revalida a vigência depois que a renovação confirma. Quando o marcador confirma primeiro, a expiração do lease preserva o resultado indeterminado.

A reversão seletiva é gerada por node database/admin/etapa15/reverter-protecao-notificacoes-pos-h1.mjs. SHA-256 d471d3cda2123e923b06b053d8b71fe36c8aff8f46bf18ab8e50aee94184d192. A guarda aceita somente o clone descartável. O ensaio comparou definições, proprietários, ACL, dependências, RLS e todas as linhas de notificações após COMMIT. A reversão conserva cancelamentos e registros posteriores à aplicação. A retirada da proteção exige manter o notificador suspenso até avaliação específica. A janela entre o marcador e o transporte permanece.

O simulador interrompeu o processo antes do transporte e após o efeito persistido com perda de resposta. Ambos os casos permaneceram indeterminados após reinício, sem repetição do envio. O journal sintético distingue os cenários. O fluxo de notificações ainda carece de uma transição dedicada de reconciliação conclusiva para registros indeterminados.

A execução Node padrão aprovou 298 de 300 testes, sem falhas. Os dois condicionais ignorados nessa execução passaram separadamente com fixtures descartáveis. O teste administrativo exige a revisão versionada crm_atualizar_usuario_acesso_revalidacao.sql, aplicada apenas no clone. A definição H1 de referência, quando submetida ao condicional sem essa revisão, retornou 23505 em vez da recusa esperada 42501. A correção administrativa continua separada do pacote de 44 etapas.

O ensaio visual reutiliza o Appsmith local e o Chromium instalado. Gere as contas pelo modo --integracao-appsmith-runtime, importe a cópia com validar_appsmith_runtime_etapa15.mjs e --somente-importacao, e execute validar_appsmith_navegador_pos_h1.mjs com origem loopback, ID da cópia, arquivo sintético, caminho do módulo Playwright e binário Chromium. As referências Git do frontend permanecem nos commits registrados acima.

As três referências de implantação permanecem idênticas. Os portões reais da janela continuam pendentes. Estado NO-GO.

Em Chromium real, os dois perfis passaram na matriz de 1366 px e 390 px para login, navegação na Central e notificações, recarga com sessão válida, logout confirmado e nova autenticação. Em celular, os cliques passaram pelo controle real do menu lateral. A restauração do estado de navegador salvo antes do logout voltou ao formulário de login, sem confirmação independente da rejeição do refresh token pelo GoTrue. O avanço do relógio da página não reproduziu a expiração no executor Appsmith, portanto expiração e revogação conclusiva continuam fora da evidência visual. Os cenários visuais de bots, prazos administrativos e erro ainda precisam de verificações específicas.

A CI passou nos cinco workflows de 60ffdfc e 9d2ce41. PostgreSQL 47018751117 aprovou os 13 modos e a consolidação. PostgreSQL do checkpoint visual 47019008997 também passou.

### Candidato administrativo de 45 etapas

O gerador gerar-candidato-administrativo-pos-h1.mjs deriva do candidato de 44 etapas e mantém sua referência e seu bloqueio. A etapa final incorpora a revisão administrativa no mesmo COMMIT. SHA-256 do pacote 79d926d77cb90f44bfb2710920743825a7055e6602692f278850053c554c1254. SHA-256 da etapa 5e71eb5f7334540ee9f32e7d436c91d31cec863bace36552e91da2cdd0010cde.

O ensaio integral, com guarda efêmera para login e banco isolados, confirmou aplicação não superusuária, rollback após falha injetada, e recusa sem alterar o alvo após troca concorrente de administrador em READ COMMITTED (42501) e REPEATABLE READ (40001). O teste executa sobre o manifesto composto.

A reconciliação de notificações ainda exige uma origem de evidência que comprove envio ou não envio e o vincule à tentativa correta. A ausência de resposta e a expiração do lease continuam insuficientes. Nenhum caminho de reenvio foi liberado. Expiração efetiva e revogação visual continuam pendentes. Estado NO-GO.

### Correlação de notificações no candidato de 46 etapas

A etapa adicional cria histórico privado apenas de novos marcadores operacionais. A gravação da tentativa participa da transação do marcador e conserva a identidade autenticada, worker, sessão, número da tentativa e resultados reconhecidos pelo fluxo atual. Os registros anteriores, as notificações simuladas e o contador da fila não recebem backfill nem mudanças de semântica. O teste com transporte simulado confirmou persistência antes do transporte e preservação da indeterminação após reinício.

O Baileys instalado 6.7.24 aceita messageId nas opções de geração, repassa o ID ao relay e retorna o envelope fullMsg. Esse retorno local não comprova entrega. O candidato não utiliza ausência de resposta ou expiração de lease para reconciliar. Journal de notificação, referência reservada de transporte, decisão administrativa conclusiva, backup/reversão dessa etapa e expiração/revogação visual seguem pendentes.

Gere os artefatos com node database/admin/etapa15/gerar-candidato-correlacao-notificacao.mjs DIRETORIO. SQL SHA-256 9ba19d8ce0e50a4fd31c9f529444e2534c590edfe61c9b384fb899abd99abf1d. Etapa SHA-256 cf0310ce6ebc98ba5eda1d93a30f8d359a0e830c3e9640a00b67835873b27a25. Estado NO-GO.

## Política aprovada de reconciliação de notificações (C01/C05–C07)

Administrador e operador podem consultar casos indeterminados e solicitar investigação. Somente administrador registra evidência técnica administrativa, aprova decisão conclusiva e autoriza eventual nova tentativa. Worker registra apenas evidência da própria tentativa, com identidade e finalidade válidas; consulta limitada ao escopo operacional. Nenhum perfil pode apagar histórico ou reenviar automaticamente caso indeterminado. A autorização não substitui prova técnica.

Contratos propostos (não expostos nesta rodada): preparação de referência persistida vinculada à tentativa; registro de evidência imutável; consulta e solicitação de investigação; decisão administrativa auditável; autorização específica de nova tentativa condicionada à prova de não envio, elegibilidade e limites. Reutilizar contratos existentes quando compatíveis. Nenhuma transição de reenvio será liberada sem homologação integral.

Estados: marcador persistido -> transporte potencialmente iniciado -> retorno local ou resultado indeterminado. Investigação não altera o estado da fila. Resultado inconclusivo ou contraditório mantém quarentena. Envio comprovado exige origem verificável e correlação inequívoca; não confundir aceitação externa com entrega. Não envio comprovado não autoriza envio imediato. Registros legados sem correlação não recebem backfill. Ausência de journal, timeout, lease expirado e envelope local não provam efeito externo nem sua ausência.

O journal independente registra somente preparação e retorno local, com HMAC, publicação exclusiva, fsync e escopo separado por ambiente/execução. Não é autoridade de confirmação externa. A referência deve ser persistida no PostgreSQL antes do transporte na futura integração. Não contém mensagem, telefone, credenciais ou lease. A chave é dedicada e não deve ser compartilhada com o journal de criação. A pasta deve ser administrativamente protegida. Sincronização de diretório no Windows permanece limitada pelo sistema operacional. Não alterar o worker até integrar e homologar a correlação SQL. Não há RPC nova de reconciliação nem liberação de reenvio neste incremento.

Retenção proposta: preservar identificadores históricos sem cascata; avaliar referências RESTRICT conforme política de exclusão de dados e ciclo de vida. A validação operacional existente mantém locks de bot, sessão, configuração e vínculo até COMMIT; novos contratos devem respeitar essa ordem e revalidar decisões administrativas. Isso não torna a chamada externa atômica com SQL.

Estado NO-GO.

### C22/C23 — candidato incremental 47 etapas (aguardando CI)
Reserva SQL exclusiva na transacao do marcador; retorno nulo em repeticao. UUID da tentativa convertido em referencia hexadecimal, passada como messageId ao Baileys. O worker atualizado exige journal preparado antes do transporte e retorno correlacionado antes da confirmacao SQL. Falhas apos marcador preservam quarentena. O registro local nao comprova efeito externo. As assinaturas legadas permanecem; drenagem e substituicao dos workers antigos sao portoes obrigatorios. Configurar chave e diretorio dedicados. Gerador: node database/admin/etapa15/gerar-candidato-reserva-notificacao.mjs DIRETORIO_NOVO. A referencia anterior permanece imutavel. Homologacao do novo incremento depende da CI e de ensaios adicionais. NO-GO.

### C22/C23 — cobertura operacional adicional
CI 4379385: 13 modos PostgreSQL e consolidacao aprovados; Node 298 aprovados, 1 falha, 5 ignorados. Correcao 2df1322: fixture CLI recebeu configuracao obrigatoria do journal e quatro negativas; Node 303 aprovados, zero falhas, 5 condicionais ignorados (47027159099); Windows e assinaturas aprovados. O workflow PostgreSQL anterior nao exercitava integracao-appsmith-runtime. Acrescentado modo backend descartavel sem Appsmith externo, incluindo GoTrue/PostgREST, transporte isolado e retorno local correlacionado. Aguardando CI. Nao comprova navegador nem efeito real WhatsApp. NO-GO.

### C24–C26 — incremento interno (aguardando CI)
Candidato 48 etapas: evidencias, investigacoes e decisoes privadas. RPCs de consulta, solicitacao e decisao inconclusiva. Nenhuma transicao conclusiva ou reenvio habilitado. Registro de evidencias pelo worker/journal e filtros globais ainda pendentes. Nao interpretar digest informado como prova externa. Teste SQL transacional com administrador, operador e identidade sem perfil; rollback da fixture. NO-GO.

### C24/C23 — persistencia do journal (49 etapas)
9f3d7ae: 5/5 workflows e 14/14 modos PG aprovados, incluindo investigacao. Novo incremento exige releitura HMAC local e persistencia de digest SHA256 do registro normalizado, antes do transporte e antes da confirmacao SQL. RPC confere identidade, sessao, lease, tentativa e referencia; fase unica e rejeicao de divergencia. Digest informado pelo worker nao prova autenticidade externa. Recuperacao de journal apos revogacao/lease expirado, ingestao administrativa, filtros globais e prova externa continuam pendentes. Aguardando CI; NO-GO.

### Preparação local em 03/12/2026

Base `adf9623`, candidato de 49 etapas, Windows PowerShell 5.1, Node 26.13.1 e Docker 29.9.3 Linux. Execução sequencial em bancos e serviços descartáveis com fixtures sintéticas. Os cinco containers e nove volumes preexistentes foram conferidos antes e depois.

| Modo | Duração | Saída |
|---|---:|---:|
| `ensaiar-workers-candidato` | 14,11 s | 0 |
| `integracao-appsmith-runtime` com `MAGIKA_H1_SOMENTE_BACKEND=SIM` | 34,18 s | 0 |

Evidências em `C:\Projetos\Magika-CRM\logs\catalogo-local-20261203-020030-9a9befc5\resultado.json` e nos logs da mesma pasta. O baseline Node continua sendo 306 aprovados, 2 ignorados e zero falhas em 14,56 s. A execução direcionada confirmou os dois condicionais ignorados:

- `test/concorrenciaAdministrativaEtapa14.test.js` cobre o rebaixamento do administrador enquanto a RPC aguarda lock. O modo `ensaiar-administrador-restrito` prepara a revisão de revalidação da RPC e fornece `MAGIKA_FIXTURE_ADMIN_A`, `MAGIKA_FIXTURE_ADMIN_B` e `MAGIKA_FIXTURE_OPERADOR`.
- `test/concorrenciaRenovacaoEtapa14.test.js` cobre renovação e início de remoção em sessões concorrentes. O modo `concorrencia-renovacao` prepara as fixtures.

Ambos exigem `MAGIKA_CONCORRENCIA_DESCARTAVEL=SIM` e `MAGIKA_CONCORRENCIA_DATABASE_URL` para um banco loopback `magika_concorrencia_*`. Use os modos do executor para preparar o SQL e as fixtures.

```powershell
# Da raiz do backend, em PowerShell com acesso ao Docker Linux local
powershell -NoProfile -ExecutionPolicy Bypass -File database/tests/run_catalogo_crm_local.ps1 -Listar
powershell -NoProfile -ExecutionPolicy Bypass -File database/tests/run_catalogo_crm_local.ps1

# Próxima rodada, quando a regressão integral estiver no escopo
powershell -NoProfile -ExecutionPolicy Bypass -File database/tests/run_catalogo_crm_local.ps1 -Todos
```

O executor lê os 14 modos do workflow e grava duração, código de saída e identificadores de falha por modo. Para C21–C34, esta rodada acrescenta evidência local dos contratos de workers e da integração de backend com GoTrue/PostgREST. A regressão local dos 14 modos e os portões de implantação continuam pendentes. Estado **NO-GO**.

### Bloco A1 — recuperação administrativa do journal

O gerador `gerar-candidato-bloco-a.mjs` acrescenta a etapa de recuperação à referência de 49 etapas. A RPC exige perfil e sessão administrativa ativos. O PostgreSQL verifica o HMAC do envelope com uma chave histórica provisionada para o worker na tabela privada, fora da API. O autor da evidência continua sendo a identidade da tentativa e a auditoria registra separadamente o administrador. O reenvio da requisição devolve a evidência existente. Envelopes autenticados conflitantes e fora de ordem ficam no histórico imutável. Ausência de reserva é classificada como legado. Lease, vínculo, fila e quarentena permanecem sem alterações.

`recuperarEvidenciasJournalNotificacao` relê as fases em ordem a partir do journal protegido com um cliente administrativo autenticado. Ausência de arquivo é retornada por fase. Falhas de integridade, acesso ao arquivo ou RPC interrompem a chamada e podem ser investigadas antes de nova execução. O HMAC vincula o conteúdo à chave histórica do journal. A evidência continua inconclusiva sobre o efeito externo.

C23–C24: cinco testes Node do journal aprovados e `integracao-appsmith-runtime` aprovado em 34,29 s no Docker descartável. Próximo incremento: paginação e filtros administrativos do A2. **NO-GO**.

### Bloco A2 — investigação e consulta paginada

C24–C28: `crm_listar_notificacoes_indeterminadas` filtra notificações WhatsApp operacionais pela classificação da última tentativa. As classificações são legado, evidência insuficiente, conflito auditado ou journal completo. Todas seguem inconclusivas quanto a efeito externo. `crm_paginar_historico_notificacao` consulta tentativas e reservas, evidências por tentativa, investigações e decisões. Use o último UUID como cursor da coleção, com limite de 1 a 100. Administradores e operadores ativos mantêm a mesma autorização de leitura.

`crm_consultar_historico_notificacao` conserva o contrato anterior e limita o JSON a 20 evidências por tentativa e 50 investigações. Para ler o restante, use a nova RPC paginada. O candidato passa a 51 etapas. O ensaio de backend descartável passou em 32,20 s, incluindo isolamento por notificação, classificação, limites e retomada por cursor. **NO-GO**.

### Bloco A3 — concorrência e controles de confirmação

O candidato de 52 etapas restringe o marcador de início ao wrapper que persiste a reserva. A confirmação operacional exige lease ativo, a reserva da tentativa e as fases `preparada` e `retorno_local` correlacionadas. A guarda SQL também cobre alterações diretas de status na fila operacional WhatsApp. As assinaturas das RPCs e o escopo isolado de integração foram preservados.

| Área da matriz C21–C34 | Evidência desta rodada |
|---|---|
| Reserva, correlação, recuperação e quarentena | Uma reserva concedida sob disputa. HMAC do Node validado no PostgreSQL. Repetição idempotente, conflito auditado, recuperação após expiração e revogação, fila ainda indeterminada. |
| Consultas, evidências e investigação | Paginação por UUID, limites JSON, isolamento entre notificações e autorização CRM. Solicitação e decisão inconclusiva idempotentes sob contenção. |
| Limites e concorrência operacional | Lease expirado recusado, limite de tentativas respeitado e reinserção/remoção concorrentes exercitadas pelas fixtures existentes. |

No Windows / Node 26, os modos `integracao-appsmith-runtime` (33,24 s), `ensaiar-administrador-restrito` (7,06 s), `concorrencia-compensacao` (6,05 s) e `ensaiar-workers-candidato` (12,12 s) passaram. A aplicação integral e o rollback injetado das 52 etapas passaram sob administrador restrito no clone. O Node encerrou com 307 aprovados, 2 ignorados e zero falhas em 14,36 s. Logs SQL em `C:\Projetos\Magika-CRM\logs\catalogo-local-20261203-022431-efec1c49`; logs Node com prefixo `catalogo-bloco-a-node-20261203-022500`.

A próxima rodada deve validar o provisionamento e o acesso às chaves históricas com papéis equivalentes aos do destino, em clone descartável. A evidência local continua inconclusiva quanto a envio ou entrega externa. **NO-GO**.

### Bloco B0 — custódia e rotação das chaves históricas

C23–C24: o candidato de 53 etapas mantém a recuperação do journal e seleciona a chave pela data imutável do marcador SQL. A rotação programada encerra a vigência anterior e conserva a chave para o histórico. Uma chave de outra vigência ou de outro escopo não autoriza ingestão. A tabela privada com RLS pertence ao responsável pelo DDL e o papel sem login `magika_custodio_journal` dispõe somente de uma função SQL de provisionamento. O administrador CRM e os papéis da API ficam sem leitura, escrita e delegação de custódia.

O ensaio descartável cobriu ownership, privilégios de função, tabela e coluna, rotação, rejeição da chave errada e recuperação em ambas as vigências. O candidato falha se já houver chaves sem vigência inventariada. O provisionamento usa parâmetros binários e a evidência autenticada continua inconclusiva sobre efeito externo. A integração e o ensaio do administrador restrito passaram em 33,22 s e 7,05 s. Próxima atividade: expiração e revogação com tokens do GoTrue descartável. **NO-GO**.

### Bloco B1 — expiração, renovação e autorização

A fixture usa GoTrue 2.198.0 e PostgREST 14.18, com JWT real de 12 segundos em uma segunda instância descartável do mesmo Auth. Administrador, operador e quatro finalidades operacionais completaram renovação antecipada, recusa do access token expirado pelo PostgREST e recuperação com o refresh da mesma sessão. A pausa do Auth causou timeout real na rede local e o PostgREST continuou aceitando o JWT ainda válido.

O logout encerrou a sessão armazenada no GoTrue e invalidou o refresh. O JWT residual ainda válido continuou autorizado enquanto o perfil permitia a operação. Em transações concorrentes sincronizadas por locks PostgreSQL, o rebaixamento do administrador recusou a RPC administrativa e preservou acesso como operador. A desativação do operador e a revogação dos quatro vínculos operacionais também recusaram operações com JWT ainda válido. A fixture de autenticação usa vínculos próprios, pois o ensaio anterior da criação revoga o vínculo que utiliza.

O backend descartável passou com a cobertura B1 e B2 em 84,72 s. Evidências em `C:\Projetos\Magika-CRM\logs\catalogo-local-20261203-024435-e7c98125\resultado.json`. A matriz C21–C34 incorpora a evidência de identidade, sessão e autorização desta rodada. **NO-GO**.

### Bloco B2 — transporte, reconexão e evidências externas

Baileys 6.7.24 foi conferido no lockfile e em `node_modules`. O adaptador fixa `getMessage` sem conteúdo para impedir que recibos `retry` obtenham uma mensagem para retransmitir. Os testes simulados exercitaram timeout, desconexão após a chamada, retorno divergente, reconexão e eventos de status e recibo tardios ou duplicados. As tentativas incertas permaneceram em quarentena e o processo reconectado executou somente uma nova tentativa elegível. A rodada Node direcionada aprovou 11 testes, com zero falhas.

A matriz de evidências de C21–C34 e o procedimento para a próxima janela estão no [contrato de transporte](contrato-transporte-notificacao.md). Próxima ação concreta: observar, em janela externa controlada, a correlação do sinal de servidor, entrega e leitura com evidência independente no destinatário. O ensaio externo segue pendente. **NO-GO**.

### Blocos C2–C5 — restauração e reversão

- C2. A CI `47117750442` perdeu `integracao-composicao` por `EIDLETIMEOUT` no registro npm, antes do ensaio SQL. A reprodução local aprovou o modo e o backend. A restauração independente comparou papéis, memberships, catálogo e oito tabelas, além de validar duas vigências restauradas, RLS e negativas com sessões próprias.
- C3. O clone restaurado continha a reserva anterior ao efeito externo simulado. O journal recuperou as duas fases com a referência original. O replay foi idempotente, a decisão ficou inconclusiva e a retomada reivindicou somente itens elegíveis. Se o backup anteceder a reserva ou faltar correlação, mantenha os consumidores suspensos e bloqueie a substituição automática até tratamento da divergência.
- C4. A falha injetada reverteu as 53 etapas em transação. Após COMMIT, o artefato de reversão devolveu `55000`, preservando históricos, reservas, evidências, investigações, decisões, chaves, contratos e permissões. Os ensaios de reversões específicas preexistentes passaram.
- C5. Os 53 hashes de entrada e os artefatos gerados foram conferidos. SHA-256 do SQL de aplicação bloqueado `46794e1cfbd3d5fe7db3b186b40b548a7797bc55adffdcdf0621ab75d1ed51d1`. Evidências locais em `C:\Projetos\Magika-CRM\logs\catalogo-local-20261203-105951-e1539773` e `C:\Projetos\Magika-CRM\logs\catalogo-c5-20261203-112300`.

Próxima ação de homologação neste checkpoint. Executar a rodada integral D no candidato consolidado e registrar o parecer interno com o SHA e a CI correspondentes. A janela externa segue pendente. **NO-GO**.

### Fechamento condicionado — C2, C4 e D (03/12/2026)

A referência funcional `01936e3321a6da0614c4d46ed45853077f20c782` passou na CI (5/5) e na rodada local (14/14, Node 308 aprovados e dois condicionais confirmados separadamente, zero falhas). C4 aceita a recusa preservativa pós-COMMIT (55000), sem alegar reversão integral ou compensação abrangente. O parecer está em [parecer-tecnico-interno-20261203.md](parecer-tecnico-interno-20261203.md).

### Referência vigente de M07

C2 concluído com cinco testes unitários, dois modos locais aprovados e inventário Docker sem novos resíduos. O volume anônimo antigo permanece como exceção preservada. D concluído em `2c0bdd4`: PostgreSQL 14/14 e consolidador aprovados, 11 testes locais com evidências sintéticas e workflow Windows aprovado na segunda tentativa do run `47156209794`. Referência operacional, estática e criação de grupos aprovadas no mesmo SHA. Evidências no [parecer interno](parecer-tecnico-interno-20261203.md). **NO-GO.**

O parecer definitivo e o executor modular foram publicados em `952289b921ea693684f2bde3602b2e1edc45f071`. Esse commit sucede os complementos documentais `b50a153` e `717c797` na mesma branch. O [roteiro operacional](homologacao-tecnica-h1.md#m08--homologação-operacional) vincula as ações disponíveis, os ensaios e as dependências externas.

### M08 e M09 — ensaios e preparação

A rodada `13b6289` aprovou os sete modos operacionais, a matriz PostgreSQL integral e a suíte Node. Para C21–C34, a rodada acrescenta evidência de autorização REST, persistência comercial, reaprovação idempotente e remoção automática com histórico, usando transporte simulado. As evidências externas continuam vinculadas aos cenários do [contrato de transporte](contrato-transporte-notificacao.md).

O [ensaio visual M08](homologacao-tecnica-h1.md#resultado-visual-no-appsmith-ce-descartável) confirmou os fluxos exercitados no desktop e a navegação, sessões e cursos em 390 px. O aceite mobile segue parcial pelo menu lateral sobre o conteúdo e pela indisponibilidade do seletor de tema. Próxima ação concreta no Appsmith: reproduzir o carregamento de Sessões e segurança e confirmar o fechamento do menu ao navegar na versão autorizada, nos dois perfis. A confirmação dos contratos administrativos e dos consumidores ativos depende da janela externa.

### Continuidade da trilha administrativa do M08

O [candidato visual corrigido](homologacao-tecnica-h1.md#revalidação-do-candidato-de-correção) passou nos quatro cenários locais. Frontend `8367a551abb4a2f117f52f0f1c756a9512046ec3`, backend ensaiado `20ea67a21f88a944ea57cfe733260aea7a07f9bf`. A aplicação publicada segue pendente de validação externa.

O [rastreamento por operação](homologacao-tecnica-h1.md#rastreamento-dos-contratos-administrativos) identificou sete ações de escrita ausentes no Appsmith versionado e os fluxos técnicos correlatos de compra, renovação e remoção. Foram confirmadas 60 recusas REST na cópia descartável, incluindo 24 após revogação de sessão. A cobertura C21–C34 aprovada para identidades, filas, vigência e recuperação continua referenciada no [contrato de transporte](contrato-transporte-notificacao.md#matriz-c21c34--complemento-de-recuperação). A evidência adicional cobre o limite de acesso administrativo aos contratos técnicos.

Próxima atividade administrativa. Identificar o consumidor efetivo de compra e renovação e aprovar o contrato de cada ação manual, com perfil, entrada, revisão de duplicidade e auditoria. A validação da versão publicada e dos consumidores ativos requer janela autorizada. **NO-GO.**

O [checklist M09](procedimento-implantacao-seguranca.md#registro-de-aceite-da-janela-m09) está registrado com os portões e a recuperação. A geração offline confirmou o pacote bloqueado de 53 etapas. O preflight direto depende de autorização e da referência revisada, e a aplicação depende ainda da variante específica do destino, da triagem atualizada e da prova de recuperação em clone. **NO-GO.**
