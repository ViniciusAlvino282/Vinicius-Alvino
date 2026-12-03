# Etapa 15 — Procedimento candidato de implantação e reversão

## Variante composta da H1

Gerar a variante de revisão com `node database/admin/etapa15/gerar-pacote-operacional.mjs <diretório-vazio> --composicao-h1`. O manifesto referencia as 11 migrations operacionais, 25 de integração, duas propostas de isolamento e cinco candidatos de laboratório na ordem ensaiada. Conferir a referência Git e os hashes SHA-256 antes de comparar a aplicação sequencial e integral. O arquivo gerado começa com um bloqueio incondicional. [Checkpoint H1](homologacao-tecnica-h1.md)

Antes de preflight remoto, preparar a lista de papéis, ACLs, funções, dependências, consumidores e migrations esperadas para o alvo confirmado. O procedimento de preflight executa comparações somente leitura com TLS e identificação do servidor. Usar a aprovação explícita para qualquer mutação posterior. A referência laboratorial H1 está consolidada. O preflight remoto permanece pendente de autorização.

Se a criação já tiver registrado tentativas depois do COMMIT, preservar `tentativas_externas`, as operações e as evidências externas. O ensaio restaurou as definições da reserva e do marcador em clone com uma tentativa posterior ao COMMIT, mantendo o estado indeterminado e o contador. Confirmar a estratégia de recuperação para cada candidato e o inventário de consumidores antes da implantação.

Estado: NÃO AUTORIZADO PARA PRODUÇÃO. Referência homologada 3f3db15, CI 46785099003: 13/13 modos, consolidação e quatro workflows aprovados.

## Histórico de checkpoints anteriores à H1

As referências abaixo registram ensaios anteriores e ficam preservadas para auditoria.

## Matriz candidata
- anon/authenticated: sem privilégios diretos nas 30 tabelas analisadas; RPCs conforme autorização de negócio.
- service_role: revogar DELETE/TRUNCATE em 18 tabelas; conservar demais privilégios conforme catálogo e contratos.
- Nove funções privadas: remover EXECUTE de PUBLIC, preservar consumidores necessários, remover EXECUTE authenticated de auditar_preferencias_usuario().
- magika_executor_notificacoes: NOLOGIN, NOINHERIT, NOBYPASSRLS, sem privilégios administrativos, sem membros operacionais; associação administrativa original com ADMIN OPTION, sem INHERIT e SET; USAGE restrito, seis funções efetivas, SELECT por coluna em 11 tabelas, UPDATE status em duas, INSERT por coluna em duas; políticas RLS restritas; proprietário de gerar_notificacoes_automaticas.
- postgres: administração e consumidor cron job 1, 11h GMT (08h Recife), 18 execuções bem-sucedidas no histórico consultado.

## Portões obrigatórios (não atendidos integralmente)
1. CI final 13/13 e consolidação: atendido em 3f3db15 no escopo de laboratório; repetir se houver alteração do candidato.
2. Confirmar versão publicada Appsmith e tipo da chave efetiva sem expor segredo; testar admin e operador.
3. Inventariar consumidores externos, incluindo conexões diretas e tarefas administrativas. Logs de 30/11 UTC: 908 registros, 718 RPC (712 POST), 183 Auth, 7 outros; nenhuma requisição DELETE ou REST direto a tabelas/views. Amostra não prova ausência de consumidores. Janela anterior móvel: 146 registros; não somar por possível sobreposição.
4. Reextrair catálogo remoto e comparar ACL, objetos, políticas, proprietários, papéis, grants por coluna, memberships, dependências e histórico de migrations. Confirmar que o trigger corrigido pertence a migration ainda não aplicada; não editar migration já aplicada em produção.
5. Aprovar sequência exata de migrations e candidato de segurança, validar capacidade de recuperação e janela fora do cron; suspender workers e entradas concorrentes de forma controlada, sem perder operações pendentes.
6. Preparar versão específica de produção com guard explícito de projeto/banco e identidade, revisão independente e ensaio equivalente. Os arquivos candidata-seguranca-aplicar.sql e candidata-seguranca-reverter.sql são exclusivos do laboratório: não remover guard nem executar diretamente no remoto.
7. Obter autorização explícita antes de qualquer mutação remota.

## Execução proposta após todos os portões
Registrar checkpoint de catálogo, contagem e estado operacional, sem exportar segredos. Aplicar DDL transacional aprovado com timeout, verificar invariantes antes do COMMIT; erro implica ROLLBACK. Após commit, verificar RPCs, ACL efetiva, RLS, autenticação admin/operador, fila e cron; retomar workers gradualmente. Não provocar envio WhatsApp real como teste de banco. Monitorar erros e duplicidade.

## Reversão
Antes de COMMIT: rollback transacional. Após COMMIT: suspender consumidores e executar reversão específica homologada para a versão implantada, preservando migrations comerciais e dados. Comparar catálogo e privilégios efetivos, conferir contagens/hashes e contratos; ACL NULL materializada pode ser funcionalmente equivalente, mas documentar diferença. Qualquer divergência inesperada bloqueia retomada. Reversão de efeitos externos WhatsApp não é coberta pela reversão SQL. Escalar para recuperação autorizada caso reversão falhe.

## Evidências
- CI CRM: https://github.com/ViniciusAlvino282/Vinicius-Alvino/actions/runs/46773013624
- CI workers reprovada: https://github.com/ViniciusAlvino282/Vinicius-Alvino/actions/runs/46773193352 ; artefato 15553747152.
- Correção trigger f8b3480.

## Checkpoint administrativo e catálogo remoto
- Comparação dos nove conjuntos exportados: 788/788 registros, zero divergências, extração original de 01/12/2026. Não equivale a snapshot atômico de todo o ambiente gerenciado.
- Remoto: postgres NOSUPERUSER, CREATEROLE, CREATEDB, BYPASSRLS, REPLICATION, LOGIN, INHERIT. Laboratório usa administrador próprio com atributos equivalentes e associações selecionadas, não replica todos os papéis internos Supabase.
- 30 tabelas/310 colunas físicas: anon/authenticated/authenticator sem privilégios efetivos nos sete direitos de tabela e quatro de coluna consultados; service_role SELECT/INSERT em 19 tabelas e 225 colunas, UPDATE/REFERENCES em 18 tabelas e 201 colunas, DELETE/TRUNCATE/TRIGGER em 18 tabelas.
- EXECUTE efetivo nas 91 funções: anon 9, authenticated 58, authenticator 9, service_role 62, postgres 91. USAGE magika_private apenas authenticated/postgres entre esses cinco. CREATE apenas postgres. Inventário agregado histórico; matriz individual posteriormente extraída e publicada, conforme checkpoint abaixo.
- e4b3a1f: associação administrativa inicial do criador preservada; grant temporário separado por grantor com ADMIN FALSE, SET TRUE e INHERIT TRUE para transferência, revogado após transferência. ADMIN original permite administrar a associação; ausência de SET/INHERIT não representa isolamento de administrador hostil. Aplicação e reversão por login próprio NOSUPERUSER aprovadas.
- Pendências: scripts definitivos, guard de destino, ensaio dos próprios scripts, versão/chave Appsmith, consumidores externos e autorização.
- CI: https://github.com/ViniciusAlvino282/Vinicius-Alvino/actions/runs/46775822857

## Checkpoint de continuidade — preflight integrado
- Referência 7e630d7: três workflows aprovados; 12 modos PostgreSQL, 6 bloqueios SQL, 23 cenários de destino, 26 de identidade/conexão, 5 TLS reais, 12 do comparador estrutural, 18 de privilégios e 3 do preflight integrado simulado. Contagens de conjuntos distintos, não uma métrica de cobertura de código.
- Matriz de referência: 185 relações/papel, 1875 colunas/papel, 455 funções/papel, 10 schemas/papel e 12 associações diretas; total 2537 registros. Os arquivos privilegios-remotos-*.json são metadados extraídos em consultas separadas, não um snapshot atômico.
- Preflight autenticado compara 788 registros estruturais e 2537 registros de privilégios em REPEATABLE READ READ ONLY. TLS, identidade e comparadores testados; execução completa via conexão direta ao Supabase ainda não comprovada. O resultado autorizado permanece false.
- 3c45aee: runner passa a ensaiar cópias em memória dos candidatos efetivamente gerados, restritas ao banco descartável e ao login administrativo do laboratório. Arquivos de revisão continuam bloqueados. Homologação PostgreSQL concluída com sucesso, 12 modos e consolidação, confirmados pela API de Actions.
- CI preflight: https://github.com/ViniciusAlvino282/Vinicius-Alvino/actions/runs/46780083601
- CI candidatos gerados: https://github.com/ViniciusAlvino282/Vinicius-Alvino/actions/runs/46780287914
- Pendências impeditivas: preflight direto com CA confiável e credenciais fornecidas por canal seguro, versão/chave efetiva Appsmith e testes admin/operador, consumidores externos, migrations e autorização expressa. Não liberar o bloqueio nem implantar remotamente nesta etapa.

## Checkpoint — reconciliação operacional (01/12/2026)
- 45 arquivos locais e 58 registros remotos: sete equivalências textuais, duas homônimas divergentes, 36 sem correspondência nominal ou textual. Não interpretar ausência de hash como autorização de aplicação.
- Referências legadas resolvidas por ALTER FUNCTION RENAME TO em 20261126125000; ambas as originais (uuid,boolean,jsonb,text) RETURNS text existem no remoto.
- Sequência candidata de 11 migrations já homologada pelo runner ensaiar_candidato_workers_etapa15.mjs; não reaplicar as duas migrations históricas divergentes. Preflight de leitura remoto: nove contratos AUSENTE; candidato: nove OK. A versão candidata dos workers não está pronta para o banco remoto atual.
- Trilha de integração: 25 migrations adicionais e duas propostas de isolamento, homologadas em laboratório; decisão de implantação separada, não descartar controles operacionais mistos sem avaliação. Schema integracao_privada ausente no remoto.
- Identificadores históricos 20261126126000 a 20261126129000 não representam minutos válidos; preservar nomes existentes até decisão de versionamento, não renomear automaticamente.
- Evidência: decisao-reconciliacao-operacional.json, commit b4d4ab6. CI https://github.com/ViniciusAlvino282/Vinicius-Alvino/actions/runs/46780287914 (quatro workflows, 12 modos PostgreSQL e consolidação aprovados).
- Portões restantes: aprovar escopo da implantação operacional versus integração, reconfirmar catálogo/ACL via TLS direto, validar Appsmith publicado e consumidores, preparar recuperação específica das migrations comerciais (reversão de segurança não equivale a reversão comercial), autorização expressa. Nenhuma execução remota autorizada.

## Pacote operacional integral — candidato não liberado
- Gerador offline gerar-pacote-operacional.mjs: 11 migrations, SHA-256 por arquivo e pacote, transação única, guard incondicional, lock_timeout 5s, statement_timeout 120s e nove contratos verificados antes de commit. Não remover guard. Referência anterior 3c45aee não homologa automaticamente a composição integral.
- CI dea39bb, run 46784550900: 11/13 aprovados; referência substituída pela homologação 3f3db15 (13/13). Novos ensaios: guard e rollback integral, equivalência com sequência individual, CRM e workers com segurança aplicada. Restauração de checkpoint no laboratório não é reversão remota de dados posteriores ao commit.
- Interromper se catálogo/ACL divergir, contrato ausente ou incompatível, bloqueio/timeout, atividade concorrente não drenada, versão/chave Appsmith não confirmada, consumidor externo não avaliado, recuperação não validada ou autorização ausente. Após commit e novas escritas, não restaurar checkpoint cegamente: preservar registros posteriores, suspender consumidores e avaliar recuperação específica. Nenhum teste deve enviar WhatsApp real.
- Pendências: resultado CI integral, validação remota TLS/identidade e compatibilidade Appsmith publicado, escopo da implantação e recuperação com dados reais, autorização expressa. Nenhuma mutação remota nesta rodada.

## Checkpoint final de homologação — 3f3db15
- CI https://github.com/ViniciusAlvino282/Vinicius-Alvino/actions/runs/46785099003: 13 modos e consolidação concluídos com sucesso; quatro workflows aprovados. Recuperação integral e composição CRM/segurança/workers aprovadas. Correção de ACL das investigações limita service_role a SELECT, testes por tabela e coluna aprovados.
- Supabase consultado via conector: postgres 17.11 (170011), current_user/session_user postgres, NOSUPERUSER, CREATEDB, CREATEROLE, BYPASSRLS, REPLICATION, INHERIT, LOGIN, TLS ativo. 58 migrations, última 20261130220741; nenhuma versão 20261126 prefixo 12/13 encontrada. Não equivale a preflight direto com CA e hostname.
- Edge últimas 24h consultadas: 83 registros, 58 RPC, 24 Auth, 1 outro, zero REST direto e zero ocorrência literal DELETE. Não somar a janelas anteriores. pg_stat_activity: seis outros processos/conexões (pgbouncer, supabase_admin, pg_cron, pg_net, postgres_exporter, PostgREST). Amostra não prova ausência de consumidores externos.
- Appsmith: referência de testes 1485312e26bf902175fe77558884b8c3016f5118, execução manual 46564593351 com URL master/production e MAGIKA_E2E_AUTH=true, 8/8 testes passaram (notebook e celular, admin/operador, revogação de sessões). Execução 46564552239 ignorou browser. Endpoint GitHub deployments indisponível via conector; versão efetivamente publicada e tipo da chave ainda não comprovados. A evidência antecede aplicação do candidato no remoto.
- Ordem proposta: confirmar escopo operacional, congelar entradas e workers em janela controlada, registrar checkpoint recuperável e operações pendentes, executar preflight direto somente leitura, validar artefatos e autorizações, aplicar segurança e pacote operacional na ordem homologada, verificar contratos e ACL antes de retomar consumidores; testar Appsmith e cron sem WhatsApp real. Não restaurar checkpoint após escritas novas sem estratégia de preservação. Guard permanece incondicionalmente bloqueado. Nenhuma mutação remota autorizada.

## Grupo 01 — auditoria Appsmith, recuperação e preflight local
- Appsmith ref 1485312: 46/46 metadados unpublishedAction examinados, 46 publishable/POST/destino correto, 43 bearer dinâmico, 3 token sem bearer; 41 RPC e 5 Auth. 32 nomes RPC, 33 assinaturas no catálogo remoto, todas authenticated e nenhuma anon, 20 service_role e 15 SECURITY DEFINER. Evidência appsmith-queries-consolidado.json, 2e38a62. Não comprova versão publicada, resolução de sobrecarga nem autorização interna individual. Nenhum segredo registrado.
- Recuperação após COMMIT: 6904441 acrescenta fixtures comerciais com dois pagamentos após pacote integral, preserva banco atualizado e restaura checkpoint somente em clone. Não é reversão comercial nem merge automático. Interromper consumidores, preservar estado atual e operações externas, investigar diferenças, escolher correção progressiva ou recuperação específica com validação e autorização; não substituir banco ativo por checkpoint se houver escritas posteriores. Homologação nova pendente.
- Preflight local: executar-preflight.ps1 (1cf2a37), senha interativa SecureString, variáveis de processo temporárias, limpeza em finally, CA confiável obrigatória. A senha precisa ser convertida temporariamente em texto para o processo Node; não registrar ambiente nem executar em estação compartilhada. Workflow 711f223 valida sintaxe Windows PowerShell 5.1 e controles estáticos, não testa credenciais reais.
- Na raiz da cópia atualizada do repositório, com dependências instaladas, executar: `powershell.exe -NoProfile -File .\\database\\admin\\etapa15\\executar-preflight.ps1 -CaFile "C:\\caminho\\certificado-ca.crt"`. Obter CA diretamente no painel oficial do projeto; não enviar senha ou certificado privado pelo chat. Resultado esperado autorizado=false, catalogoComparado=true, privilegiosComparados=true. Falha impede implantação; não desativar TLS nem usar pooler como substituição sem revisão.
- Referência homologada permanece 3f3db15 até confirmação da nova CI. Portões de versão/chave publicada, consumidores externos, TLS direto e recuperação específica continuam abertos. Nenhuma mutação remota.

## Procedimento vigente pós-H1

**Estado anterior esperado.** Catálogo e ACL da base congelada, histórico de migrations revisado para o projeto confirmado e nove contratos candidatos ausentes na fixture base. Para o alvo real, compare as versões já aplicadas e a sequência de 11 migrations operacionais, 25 de integração, duas propostas e cinco candidatos. Divergência em qualquer evidência interrompe a preparação. A ausência de uma referência operacional revisada produz bloqueio.

**Estado posterior esperado.** Contratos do SQL H1, políticas completas, papéis restritos, rotas legadas sem EXECUTE pelos papéis API e quatro identidades dedicadas. O check pós-DDL é parte do artefato bloqueado em preflight-contratos-workers.sql. O preflight de conexão, ao contrário, compara o catálogo anterior e inventaria a situação inicial em REPEATABLE READ READ ONLY. O check pós-DDL não substitui o check de destino.

1. Identificar commit, manifesto, hash dos arquivos, dependências Appsmith e inventário de consumidores. Confirmar versão atualmente publicada, cron ativo, produtores de fila, consumidores Node e integrações externas. Um nome encontrado no código é candidato a consumidor, não evidência de atividade.
2. Obter autorização específica para o preflight remoto. Preparar fora do repositório uma referência JSON revisada com migrations (lista ordenada de objetos version e name), candidatas (36 versões na ordem do manifesto) e hashes SHA-256 dos inventários fonte. Fornecer o caminho por MAGIKA_PREFLIGHT_REFERENCIA e CA confiável em CaFile. O launcher solicita a senha via SecureString. Divergências bloqueiam, inclusive quando a referência falta ou seu escopo não coincide. Esta rodada usou apenas laboratório.
3. Antes de qualquer aplicação futura, preparar e homologar separadamente uma variante de produção com identidade, hash e controles próprios para projeto, host, banco e executor não superusuário. A variante H1 permanece bloqueada. Exigir autorização de janela, backup verificável e prova de restauração em clone.
4. Suspender agendadores e produtores confirmados, parar novos ciclos e aguardar drenagem de chamadas externas. Preservar leases, journals e operações indeterminadas. Verificar que nenhum worker mantém a sessão do bot e que cron não executará na janela. Registrar estado da fila e checkpoint antes de prosseguir.
5. Na variante de produção autorizada, repetir a validação de destino antes da transação, aplicar na ordem do manifesto e verificar invariantes e contratos antes do COMMIT. Em erro, lock inesperado, timeout, mudança de destino ou divergência, interromper e executar ROLLBACK. O pacote de revisão desta branch interrompe incondicionalmente.
6. Depois do COMMIT, conferir catálogo, RLS, ACL, memberships, contratos, contagens e indeterminadas. Retomar primeiro as dependências e os produtores autorizados. Ativar um worker por vez sobre a sessão canônica, conferir o vínculo e o ciclo, depois avançar para o próximo. Retomar o cron conforme inventário e janela confirmados. Suspender novamente se um contrato, lease, autorização ou efeito divergir.
7. Em falha pós-COMMIT, congelar novos efeitos e preservar o banco com escritas posteriores. Restaurar cópia pós-uso em clone, comparar catálogo, períodos, tentativas, indeterminadas e efeitos já produzidos. Reversão seletiva exige prova de preservação de dados. A escolha de destino e eventual corte requerem autorização própria. Operações antigas sem titular ou com histórico ambíguo continuam preservadas e bloqueadas.

### Inicialização dedicada dos workers

Use quatro arquivos locais fora do checkout: notificacao.env, inclusao.env, remocao.env e criacao.env. Copie os modelos em configuracao-workers e preencha em canal local seguro. Controle permissões dos arquivos pelo sistema operacional. Para cada executor use e-mail e UUID próprios. Todos usam o mesmo projeto, bot, sessão, conta e diretório canônico, com o bloqueio nativo do Baileys. Em um único host, execute npm run worker:operacional -- finalidade caminho-da-pasta. Para alternar, aguarde o encerramento completo e liberação do diretório. O launcher não carrega .env compartilhado e repassa somente as variáveis declaradas e o ambiente mínimo do sistema.

### Evidências e portões

O inventário do Appsmith analisou 106 ações importáveis, 32 nomes distintos de RPC e nenhum caminho lexical até os nomes revogados no catálogo congelado. O método não resolve SQL dinâmico ou overloads e precisa ser confrontado com inventário de produção autorizado. Sincronização, auditoria de participantes e envio manual permanecem bloqueados. Para eventual auditoria administrativa, exigir projeção por grupo e participante exatos, sem leitura integral de alunos e sem credencial de serviço. Validar separadamente a necessidade, as permissões e a evidência dessa ferramenta.

Portões que restam para implantação: referência suplementar revisada e preflight remoto autorizado, inventário efetivo de consumidores, confirmação do Appsmith publicado, homologação da variante não superusuária de produção, provisionamento seguro de identidades, janela e backup aprovados, e autorização explícita para aplicar e retomar. Nenhum destes portões é concedido pelo manifesto.

### Registro de aceite da janela M09

Use estas verificações com o procedimento pós-H1 acima e o [roteiro M08](homologacao-tecnica-h1.md#m08--homologação-operacional). Para cada verificação, registre responsável, horário, SHA, referência à evidência e resultado. A referência técnica interna é `2c0bdd4` e o candidato de 53 etapas continua bloqueado.

| Momento | Evidência exigida para avançar | Ação diante de falha |
|---|---|---|
| Preparação | Aceite operacional M08, versão do Appsmith, consumidores efetivos, destino e executor conferidos. Referência e variante de produção revisadas, autorização de janela registrada. | Manter NO-GO e resolver divergências antes da janela. |
| Antes da transação | Produtores suspensos, consumidores drenados, leases e indeterminadas registrados. Backup íntegro e restauração validada em clone, com referência das escritas e dos efeitos conhecidos. | Manter suspensões necessárias, preservar dados e interromper a troca. |
| Antes do COMMIT | Identidade TLS e preflight coerentes com o destino. Verificações transacionais de versão, catálogo, ACL, RLS, contratos, invariantes e filas aprovadas. | Executar ROLLBACK diante de divergência, lock inesperado, mudança de destino ou timeout. |
| Depois do COMMIT | Conferir contratos, permissões, históricos, sessões, filas e indeterminadas. Revalidar o CRM e retomar identidades dedicadas uma a uma, com evidência por ciclo. | Suspender novos efeitos, preservar escritas e journals e comparar em clone. O bloqueio pós-COMMIT permanece ativo. Avaliar recuperação específica com decisão própria. |

#### Checklist da janela

- [ ] **Autorizar a preparação.** Registrar operador, revisor, aprovador, intervalo da janela e contatos de contingência. Fixar a versão publicada do Appsmith, o SHA dos consumidores e a identidade do projeto, banco, executor, cron e sessão do bot. Cada consumidor precisa de responsável e método de parada e retomada.
- [ ] **Conferir destino e artefatos.** Executar preflight direto somente leitura com TLS verificado, confrontar a referência aprovada e revisar migrations, catálogo, permissões e contratos. Registrar o SHA e o hash da variante específica de produção homologada com o executor não superusuário. O pacote de 53 etapas continua bloqueado no laboratório.
- [ ] **Congelar novas operações.** Suspender produtores, cron e novas reivindicações de workers. Drenar chamadas em curso e registrar filas, leases, tentativas, correlações e indeterminadas com chaves estáveis em evidência restrita. Confirmar ausência de lease ativo e liberação da sessão canônica. Preservar itens em quarentena e revalidar as filas legadas individualmente.
- [ ] **Verificar a recuperação.** Registrar o ponto consistente de recuperação após estabilizar as escritas, cobertura, checksum, custódia, RPO e RTO acordados. Restaurar em clone isolado com consumidores desativados. Conferir catálogo, ACL/RLS, funções, sequências, dados comerciais, filas e journals, e medir a duração. Verificar em separado a recuperação de objetos do Storage e de outros estados externos, se usados. O backup do banco do Supabase cobre metadados do Storage. [Documentação de backups do Supabase](https://supabase.com/docs/guides/platform/backups)
- [ ] **Decidir antes de aplicar.** Conferir o registro de aceite M08 e cada pré-requisito imediatamente antes da transação. Manter NO-GO perante referência divergente, dependência sem inventário, triagem inconclusiva com efeito potencial ou falta de evidência. Exigir autorização explícita para aplicar a variante aprovada.
- [ ] **Verificar antes e depois do COMMIT.** Aplicar pela ordem do manifesto da variante aprovada. Verificar catálogo, ACL/RLS, contratos, invariantes comerciais, filas e quarentena antes do COMMIT. Em erro, timeout ou bloqueio inesperado, executar ROLLBACK. Após COMMIT, refazer as verificações e registrar o ponto de recuperação pós-aplicação com as novas escritas.
- [ ] **Retomar com autorização própria.** Reconciliar pagamentos, matrículas, vigências, remoções, notificações e efeitos já observados. Validar CRM e identidades com tráfego controlado. Retomar um consumidor por vez e registrar o resultado do ciclo. Retomar o cron após confirmar estabilidade. Suspender imediatamente diante de duplicidade, falha de contrato, lease inesperado ou novo resultado indeterminado.
- [ ] **Conter falha pós-COMMIT.** Voltar a suspender produtores e consumidores afetados. Preservar o estado atual, as evidências externas e os journals. Restaurar cópia pós-uso em clone, comparar o ponto anterior e as escritas posteriores e decidir separadamente por correção progressiva ou recuperação específica. A recusa preservativa `55000` permanece ativa.

O registro da janela deve vincular o ponto de recuperação, resultado da comparação no clone, checklist, identificação por etapa e decisão assinada. Guarde os logs fora do Git e proteja qualquer dado do destino conforme o acesso autorizado.

### Reprodução local

- Candidato vigente de 53 etapas e manifesto bloqueados: `node database/admin/etapa15/gerar-candidato-bloco-b.mjs DIRETORIO_VAZIO`. Confira o hash com o [parecer M07](parecer-tecnico-interno-20261203.md).
- A preparação M09 reproduziu os hashes de aplicação e de recusa pós-COMMIT do manifesto de 53 etapas em `C:/Projetos/Magika-CRM/logs/m09-pacote-bloqueado-20261203-153255/conferencia.json`. A variante específica de produção continua como pré-requisito da janela autorizada.
- Reprodução histórica do pacote H1 de 43 etapas: `node database/admin/etapa15/gerar-pacote-operacional.mjs DIRETORIO_VAZIO --composicao-h1`. O gerador `gerar-manifesto-liberacao.mjs` segue vinculado a essa referência histórica.
- Consumidores: node database/admin/etapa15/inventariar-consumidores-pos-h1.mjs CHECKOUT_APPSMITH ARQUIVO_NOVO
- Base e inventário: node database/tests/run_catalogo_crm_etapa14.mjs --preflight-workers-base
- Renovação condicional: node database/tests/run_catalogo_crm_etapa14.mjs --concorrencia-renovacao
- Recuperação: node database/tests/run_catalogo_crm_etapa14.mjs --ensaiar-reversao-candidata ARQUIVO_NOVO

A coleta inicial autorizada, em uma janela futura, pode usar executar-preflight.ps1 -CaFile CA -Coletar. Ela exige a mesma identidade TLS e produz contagens e hashes auditáveis, versões de migrations e as exceções históricas identificadas. O estado fica AGUARDANDO_REVISAO_INDEPENDENTE, com código diferente de zero. Nenhuma referência é atualizada automaticamente. Um revisor deve conferir o inventário com a evidência de origem antes de fornecer MAGIKA_PREFLIGHT_REFERENCIA.

O ensaio ensaiar-administrador-restrito executou as 43 etapas com login não superusuário e testou rollback por falha imediatamente antes do COMMIT. A cópia efêmera exigiu delegação temporária de SET ROLE para transferir proprietários e CREATE nos dois schemas pertinentes. O ensaio conferiu que os três acessos foram retirados. O hash dessa cópia fica no log do ensaio e vincula apenas o guard e as delegações daquele laboratório. Ela não é variante de produção. A regressão condicional de administradores transferiu o titular único sem desabilitar a restrição do catálogo. A regressão condicional de renovação usou as fixtures operacionais do modo concorrencia-renovacao.

### Alternativa de coleta via Session Pooler (candidata)

A rede da estacao nao alcancou o endpoint direto IPv6; TCP IPv4 para aws-1-us-west-2.pooler.supabase.com:5432 foi confirmado. O launcher aceita -Conexao SessionPooler exclusivamente com -Coletar, usuario postgres.zdxrznerbxxdxdhlhmle. A CA deve ser confiavel para o hostname do pooler; nao desabilitar verificacao. A primeira instrucao SQL e BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY e a identidade postgres e TLS do backend continuam obrigatorias. Para evitar startup options potencialmente incompatíveis com o proxy, nessa modalidade elas nao sao enviadas; o timeout de consulta do cliente e 20 segundos. Nao usar transaction pooler. A coleta nao equivale a preflight direto nem a autorizacao de DDL. A conexao real e TLS de ambos os segmentos ainda precisam ser confirmados; se a identidade ou TLS do backend falhar, interromper. A cadeia de certificados do pooler pode diferir da conexao direta. Nao substituir CA por certificado nao verificado. Testes de laboratorio nao comprovam comportamento do servico gerenciado.

Comando (apos CI): powershell.exe -NoProfile -File .\\database\\admin\\etapa15\\executar-preflight.ps1 -CaFile "C:\\Users\\vinic\\Downloads\\prod-ca-2021.crt" -Conexao SessionPooler -Coletar

## Portão específico de transição das filas legadas

A amostra agregada revisada contém 27 registros. Seis registros terminais ficam preservados e 21 passam por triagem individual. A lista sintética replica apenas os totais e tipos. A decisão observada para cada fixture não autoriza a mesma decisão em um registro remoto.

1. **Suspender e drenar.** Confirmar produtores de fila comercial, workers, publicação Appsmith, tarefas administrativas e consumidores externos no inventário da janela. Suspender produtores e novas reivindicações, registrar o estado e o horário do Cron e, em janela autorizada, pausar a tarefa programada identificada no preflight. Aguardar a conclusão ou o registro da indeterminação de cada chamada em trânsito. Registrar leases, marcadores, tentativas e sessões. Lease expirado após início exige reconciliação, com a fila ainda suspensa.
2. **Conferir a fila.** Preservar as cinco concluídas e a falha histórica. Quatro indeterminadas sem titularidade continuam em quarentena até prova conclusiva e autorização específica. Para as oito pendentes, revalidar pagamento, matrícula, grupo, concessão ou reinserção, vigência e operações concorrentes. Revalidar separadamente as nove notificações pela modalidade, agenda, semântica do evento e vigência. Tratar canal interno pela rotina própria.
3. **Impedir envio obsoleto.** No pacote H1, a RPC de notificações seleciona o aviso WhatsApp sintético vencido em agenda. A RPC filtra a notificação interna e as quatro do tipo remoção pendente. A seleção dos quatro avisos de acesso não confirma a vigência do conteúdo. Portanto, manter o worker de notificações suspenso até revisar cada registro legado e aprovar tratamento verificável dos avisos obsoletos, com histórico preservado. Um sucesso de reivindicação no PostgreSQL não autoriza envio.
4. **Aplicar e comprovar recuperação.** Verificar manifesto, ordem e hashes da variante aprovada na janela. O candidato laboratorial vigente tem 53 etapas. Fazer backup consistente e restaurar em outro banco antes de qualquer autorização de corte. Comparar catálogo, ACLs, contagens e registros. Interromper antes do COMMIT em divergência. Em falha pós-COMMIT, congelar efeitos e trabalhar sobre backup pós-uso em clone, preservando escritas posteriores e provas externas.
5. **Retomar de forma controlada.** Confirmar contratos, filas e vínculo dedicado de cada consumidor. Retomar somente consumidores com triagem concluída, um worker por vez com a sessão canônica. Acompanhar tentativas e ausência de duplicidade. Reativar cron apenas após validar o inventário e os resultados iniciais. Qualquer indeterminação nova, conflito de lease ou discrepância de catálogo interrompe a retomada.

Reprodução local: node database/tests/run_catalogo_crm_etapa14.mjs --integracao-composicao. Para aplicação e reversão sequenciais e integrais, node database/tests/run_catalogo_crm_etapa14.mjs --ensaiar-reversao-candidata ARQUIVO_NOVO. O manifesto offline e o SQL bloqueado são gerados com os comandos da seção de reprodução. Nenhum desses procedimentos libera execução remota.
