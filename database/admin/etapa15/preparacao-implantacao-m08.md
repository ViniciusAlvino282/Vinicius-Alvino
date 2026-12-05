# Preparação da implantação M08

**NO-GO.** O pacote de revisão combina a base da Etapa 15, H1, M08 e a candidata de segurança. O artefato SQL gerado contém bloqueio incondicional. O ensaio substitui guardas somente em memória e somente em um banco descartável com login sintético. Uma futura variante para o destino exige preflight direto revisado e autorização explícita.

## Destino e evidência

A leitura de 05/12/2026 identificou o projeto aprovado, ativo, PostgreSQL 17.11 e plano Free. O conector Supabase executou `REPEATABLE READ READ ONLY` e `ROLLBACK` com a identidade de catálogo `postgres/postgres`. Os nove resumos de conjuntos coincidiram com o catálogo versionado de 01/12, incluindo 91 funções. A comparação normalizou CRLF, ordenou ACLs por entrada e comparou o hash dos itens normalizados em cada conjunto. Os corpos das sete funções públicas críticas e seus proprietários também coincidiram. A comparação de 2.537 registros de privilégios efetivos conferiu relações, colunas, funções, schemas e memberships.

O preflight direto da Etapa 15 exige a CA do destino, credencial administrativa no processo e a referência operacional revisada. A CA foi localizada. Na estação autorizada, usar `executar-preflight.ps1 -CaFile <arquivo-da-CA> -M08 -Coletar` para coleta ou `-M08` com `MAGIKA_PREFLIGHT_REFERENCIA` para comparação. Em redes apenas IPv4, a coleta M08 pode usar `executar-preflight.ps1 -CaFile <arquivo-da-CA> -M08 -Coletar -Conexao SessionPooler`; após revisão independente, a comparação também pode usar `-M08 -Conexao SessionPooler` se `MAGIKA_PREFLIGHT_REFERENCIA` aponta para o arquivo aprovado. O Pooler valida TLS do endpoint e a identidade PostgreSQL, e as consultas rodam em `REPEATABLE READ READ ONLY`; `pg_stat_ssl` demonstra criptografia da sessão ao PostgreSQL, mas não valida o certificado do backend no proxy. A trilha via Pooler pode satisfazer G03 após revisão independente de log, referência, projeto/usuário, inventário, estrutura e privilégios, documentando essa limitação. Coleta concluída retorna código 2 e continua não autorizativa; falha retorna 1. Consultar [evidencia-preflight-m08.json](evidencia-preflight-m08.json) e reexecutar [preflight-notificacoes-m08.sql](preflight-notificacoes-m08.sql) imediatamente antes de uma possível janela de corte.

### Base observada e lacunas pós-H1

- A fila e os períodos têm RLS, com proprietário `postgres`. O consumidor atual é autorizado via `service_role` nas cinco RPCs do worker. O catálogo registrou 18 tabelas públicas com `TRUNCATE` efetivo para esse papel. A candidata de segurança retira esse privilégio e endurece os auxiliares privados.
- Nenhuma das três migrations M08, as relações de identidade e as novas RPCs estavam instaladas. A presença de colunas de lease no destino não comprova instalação da cadeia H1.
- O pacote recompõe os três chamadores da renderização e a antecedência configurável do gerador original, mantendo os filtros que separam execuções de integração introduzidos pelo H1. Acrescenta ao executor apenas a leitura de `execucao_integracao_id` em `periodos_acesso` e `participacoes_grupo`, além da execução do auxiliar privado M08. A composição em laboratório detectou a falta dessas permissões.
- O manifesto reserva ordem e hashes para a base, isolamento CRM, trilha de integração, candidatas de identidade e workers, recomposição de modelos, três migrations M08, segurança, ACL complementar e verificação. Confirmar separadamente a configuração do Auth Hook, credenciais dedicadas, vínculo de sessão e versão do worker e do Appsmith no destino. Esses elementos externos não são instalados pelo SQL.

## Consumidores e contratos

| Consumidor | Evidência | Verificação no destino |
|---|---|---|
| Cron PostgreSQL | Job 1 ativo, `0 11 * * *` em GMT, papel `postgres`, chama `gerar_notificacoes_automaticas()`. Sete execuções bem-sucedidas em sete dias no recorte. | Confirmado. Equivale a 08h em São Paulo na data do recorte. Confirmar cadência de recuperação e janela de mudança antes de ativar. |
| Gerador e produtor de vencimentos | `gerar_notificacoes_automaticas()` chama `processar_acessos_vencidos()`, renderiza com modelos e insere na fila. | Corpos da base conferidos. No modo inicial `legado`, o pacote mantém o produtor de proximidade. |
| Worker de notificações Node | `src/worker.js` chama `reivindicar_notificacoes`, `iniciar_envio_notificacao` e as RPCs de sucesso, falha e indeterminação. Autenticação dedicada testada no H1 via GoTrue e PostgREST. | Código e contratos confirmados. Processos, versão, identidade e sessões reais dos executores ainda exigem confirmação. |
| Worker de integração | `src/notificacoesIntegracao.js` usa `reivindicar_notificacoes_integracao`; escopo de execução de teste separado. | Código confirmado. Uso ou ausência de uso no destino ainda exige validação. |
| Appsmith | `Custom1` emite `onMarcoNotificacao`; `ConfigPainel.executarMarcoNotificacao` envia JSON via POST para `/rest/v1/rpc/*`, com JWT da sessão `PainelSeguro`. `AuthMagika` e queries REST de login/logout mantêm a sessão de acesso. | Branch confirmada. A consulta aos dados do M08 está condicionada às RPCs e à publicação posterior autorizada. |
| Consumidores indiretos e externos | Remoção, vencimentos, renovação, mensagens manuais, administração, chamadas REST por outros sistemas e automações fora dos repositórios. | Categorias existentes preservadas no ensaio. Deixar a lista aberta até confrontar deploys, acessos e owners com o responsável. Ausência numa busca e amostra de conexões não comprovam ausência operacional. |

As nove RPCs M08 permitem `EXECUTE` para `authenticated` e validam perfil no servidor. Histórico e exclusão exigem administrador. O catálogo privado M08 mantém RLS, sem privilégios diretos para `anon`, `authenticated` ou `service_role`. A mudança de modo é do proprietário e o auxiliar do gerador pertence ao limite de execução do papel dedicado. As cinco RPCs existentes do worker preservam as assinaturas e passam para o contrato H1 com vínculo autenticado. Conferir o manifesto canônico e as assinaturas no pós-check `verificar-pacote-m08.sql`.

## Fila legada, drenagem e investigação

No recorte remoto havia dez notificações. Duas eram avisos de proximidade legados pendentes, agendados em 24/11 e 04/12 no fuso de São Paulo. As outras eram três `acesso_vencido` e cinco `remocao_pendente`, todas pendentes. Nenhuma tinha tentativas, worker, lease, início de envio, confirmação ou identificador externo; zero em processamento, enviadas, com falha ou com resultado indeterminado. É um recorte pontual, sem impedimento de lease observado naquele instante.

Após autorização futura, levantar novamente a fila e o estado de cada consumidor imediatamente antes do corte. Impedir novas reservas na janela aprovada por controles operacionais existentes, aguardar transportes abertos e documentar contagens e evidências. Pendências da chave legada sem efeito externo são tratadas pela troca de modo homologada, com justificativa. Um lease em processamento bloqueia o corte; seu vencimento não comprova ausência de efeito. Se não houve início, verificar lease, relógio e eventual tentativa de resolução do destinatário. Se houve início, confrontar journal, identificador externo, confirmação e registro do transporte. Divergências ou evidência insuficiente devem permanecer indeterminadas. Reconciliar somente pelos caminhos administrativos existentes, depois de autorização. Preservar oportunidade, tentativa e resultado. Confirmar novamente que não existe bloqueio antes de ativar.

## Backup e recuperação

O plano Free recomenda exportação lógica e cópia fora do serviço. Backups diários gerenciados e PITR aparecem na documentação para planos pagos. Validar a retenção efetivamente disponível antes da janela. [Backups do Supabase](https://supabase.com/docs/guides/platform/backups)

Preparar um serviço PostgreSQL protegido `magika-m08-destino` com host direto conferido, `sslmode=verify-full`, CA do painel e senha entregue por mecanismo local seguro. Usar diretório restrito e criptografado fora do checkout. Os comandos abaixo ficam preparados para a janela autorizada.

```powershell
pg_dump --dbname="service=magika-m08-destino" --format=custom --file="m08-antes.dump"
pg_dumpall --dbname="service=magika-m08-destino" --roles-only --no-role-passwords --file="m08-roles.sql"
pg_restore --list "m08-antes.dump"
Get-FileHash -Algorithm SHA256 "m08-antes.dump","m08-roles.sql"
```

Conferir exit codes, lista do arquivo, hashes, roles e memberships, owners, ACLs, RLS, Auth, cron e histórico. Preservar as dependências e parâmetros de integração pelo procedimento gerenciado quando o serviço não permite exportar algum objeto. O arquivo de roles omite senhas. O dump pode conter dados pessoais e hashes de autenticação. Armazenar fora da estação e registrar custodiante e retenção. Objetos do Storage e configuração externa do Auth Hook e workers requerem cópias próprias. [Backup e restore com a CLI](https://supabase.com/docs/guides/platform/migrating-within-supabase/backup-restore)

No laboratório, `pg_restore --exit-on-error --single-transaction` restaurou o dump em banco vazio do mesmo PostgreSQL descartável, com os roles do cluster disponíveis. A comparação conferiu fila, marcos, horários, oportunidades, trilha, owners, ACLs efetivas e RLS. Para outro cluster, revisar roles e extensões primeiro e reinstalar apenas as dependências compatíveis.

Antes do commit, reverter transacionalmente diante de divergências. Depois do commit, acionar a pausa se contrato, lease, autenticação ou transporte divergirem. A pausa preserva a trilha e aceita a confirmação tardia de transportes já iniciados. Se for necessária recuperação, arquivar primeiro o estado posterior e reconciliar o delta por identidade da oportunidade e tentativa antes de qualquer restauração sobre destino. Restaurar a cópia num clone e confrontar estados e efeitos externos. Nunca sobrescrever a fila com um snapshot antigo presumindo que os avisos posteriores possam ser reenviados. Usar a reversão estrutural das migrations anteriores somente nos cenários sem uso descritos em seus scripts.

## Geração e ensaio

```powershell
node database/admin/etapa15/gerar-pacote-operacional.mjs "$env:TEMP/magika-m08-revisao" --pos-h1-m08
node database/tests/run_catalogo_crm_etapa14.mjs --ensaiar-administrador-restrito --m08
node database/tests/run_catalogo_crm_etapa14.mjs --ensaiar-marcos-notificacao-m08
node database/tests/run_catalogo_crm_etapa14.mjs --integracao-marcos-auth
```

A saída contém o SQL bloqueado e o manifesto. O pacote de revisão não registra versões no histórico Supabase. Antes de liberar, definir e revisar o registro das versões aplicáveis conforme o mecanismo escolhido, com verificação de sobreposição e de execução única. Manter o reaplicador automático desabilitado durante o corte autorizado. Comparar com [manifesto-pacote-m08.json](manifesto-pacote-m08.json). Os próprios testes aplicam o pacote integral com guardas efêmeros, verificam rollback por falha antes do commit, conferem o modo `legado` e chamam o gerador sob seu executor efetivo. O ensaio de recuperação ativa somente no laboratório e restaura sem perder dados. O ensaio de autenticação usa GoTrue, PostgREST e transporte WhatsApp simulado.

A identidade `marco_notificacao:<aluno_id>:<grupo_id>:<dia_civil>` é protegida também pelo índice estrutural de oportunidade. Renovação contínua e mudanças de período ou vencedor reutilizam essa oportunidade. Uma interrupção seguida de reinício no mesmo dia não abre outra oportunidade porque o dia de início é excluído. Sobreposições equivalentes são auditadas e consolidadas. Sobreposições diferentes exigem ajuste da configuração ou decisão comercial. Ativar somente após confirmação dos consumidores, novo inventário da fila, backup verificável, interface autorizada e todos os portões aprovados.

## Portões de liberação no recorte

| Portão | Situação | Evidência ou condição pendente |
|---|---|---|
| G01 | Aprovado para revisão | Manifesto de 51 etapas com dependências, ordem e hashes. Registrar versões na futura janela pelo mecanismo homologado. |
| G02 | Identidade confirmada pelo conector | Projeto esperado, PostgreSQL 17.11 e sessão de leitura confirmados. A autenticação direta do endpoint pertence a G03. |
| G03 | Bloqueado para liberação | Nove conjuntos estruturais e 2.537 registros de privilégios batem com a base. Falta a execução direta com CA, credencial e referência operacional revisada. |
| G04 | Parcial | Cron confirmado. Contratos em laboratório aprovados. Faltam confirmação dos deploys, Auth Hook, vínculos e consumidores externos. |
| G05 | Concluído no recorte | Dois avisos legados pendentes, sem lease. Atualizar imediatamente antes do corte. |
| G06 | Concluído no recorte | Zero resultados indeterminados e zero confirmações. Repetir a consulta antes do corte. |
| G07 | Preparado e ensaiado | Dump e restore descartáveis aprovados. Backup do destino fica para a janela autorizada. |
| G08 | Aprovado em laboratório | Aplicação integral restrita, falha transacional com rollback, contratos, identidade e recuperação. A variante do destino requer revisão antes de remover quebras de execução. |
| G09 | Roteiro preparado | Testes isolados de contrato e widget executados; homologação no runtime publicado fica para a autorização correspondente. |
| G10 | Pendente | Implantação, publicação e ativação dependem de autorizações explícitas. |
