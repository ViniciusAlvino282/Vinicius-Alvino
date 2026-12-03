# Magika CRM · Homologação técnica H1 da Etapa 15

Atualizado em 02/12/2026. H1 homologada em laboratório. Implantação **NO-GO**.

A referência inicial da branch `codex/continuidade-etapa14` é `68875740e89937989dd2e903f59f9b207d0e2751`. A referência homologada anterior, `cbf1c3506850f2275c7b2a768edaba7091e5d4a0`, cobre a composição de identidade sobre as 11 migrations operacionais. A referência H1 é a revisão da branch que contém este fechamento e o manifesto com o SHA-256 registrado abaixo.

| Bloco | Resultado no laboratório | Evidência de aceite |
| --- | --- | --- |
| A · Composição SQL e autorização | Homologado | Contratos e ACLs verificados, rotas antigas fechadas para os papéis da API, revogação concorrente comprovada na RPC dedicada. |
| B · Workers | Homologado | Quatro processos operacionais em subprocessos isolados, GoTrue e PostgREST reais, transporte simulado, criação individual e múltipla. |

| C · Concorrência e recuperação | Homologado | Limites 1, 3 e 10, revogação, falhas temporárias, reinício, preservação de efeitos, retorno perdido e reconciliação comprovada. |
| D · Central de Operações | Homologado | 24 ações Q_Config pelo executor Appsmith CE local, com estados e contagem validados no navegador. |

| E · Pacote | Homologado | Pacote bloqueado de 43 etapas, aplicação integral e sequencial, rollback e restauração integral pós-uso em clone. |

## Evidência do candidato inicial

- Quatro workflows de push concluídos com sucesso em `6887574`. O PostgreSQL executou os 13 modos e a consolidação. O job de composição `143470402279` executou a regressão funcional legada antes da instalação do candidato. [PostgreSQL](https://github.com/ViniciusAlvino282/Vinicius-Alvino/actions/runs/46884054765) · [Assinaturas](https://github.com/ViniciusAlvino282/Vinicius-Alvino/actions/runs/46884054853) · [Windows](https://github.com/ViniciusAlvino282/Vinicius-Alvino/actions/runs/46884054937) · [Criação de grupos](https://github.com/ViniciusAlvino282/Vinicius-Alvino/actions/runs/46884055018)
- `npm.cmd test` no checkpoint inicial retornou código 0, com 277 aprovados, zero falhas e dois ignorados. Os ignorados requerem as fixtures PostgreSQL específicas dos testes de concorrência administrativa e de renovação versus remoção.

## Evidência da composição funcional

- `node database/tests/run_catalogo_crm_etapa14.mjs --integracao-composicao` retornou código 0 no PostgreSQL descartável. O runner instalou o candidato, clonou o catálogo para o teste funcional e manteve os 21 bloqueios validados no banco de origem. O clone executou 54 casos de fronteira em reivindicações específicas, em lote e simuladas, mais 20 recusas de identidade com comparação da fila. A configuração do bot e a configuração da execução foram exercitadas com valores distintos.
- Três conexões independentes comprovaram vencedor único no lote, estado prévio antes do COMMIT, persistência da tentativa e do lease após o COMMIT e bloqueio e efetivação da revogação. O ensaio verificou apenas a presença do lease nos resultados auditáveis.
- O fluxo com os entrypoints dos workers percorreu criação individual e múltipla, inclusão, renovação, notificações, remoção e reinserção compensatória. O transporte WhatsApp simulado persistiu efeitos no PostgreSQL. As perdas de resposta após COMMIT preservaram os efeitos e a repetição da confirmação não duplicou a mutação. O Auth dos workers nesse fluxo usa uma ponte sintética que aplica o papel e as claims da fixture no SQL.
- Os 31 contratos da integração e os privilégios do papel técnico passaram antes e depois da aplicação. Conexões separadas confirmaram o rollback transacional, a restauração das quatro definições após COMMIT e a preservação dos contratos, ACLs e proprietários registrados.
- O limite de inclusão e remoção simulado é privado por execução, com padrão 3 e faixa 1–10 em laboratório. O limite operacional continua vinculado ao bot da sessão autenticada. O candidato consulta o limite uma vez por reivindicação e conserva a ordem de locks da autorização existente.
- A primeira composição funcional foi publicada em `994d3db8183fd664e987a1e19b76291b0baacf7c`. Conferidos pela API os quatro workflows, os 13 modos PostgreSQL e a consolidação. Foram inspecionados `resultado.json` e `execucao.log` no artefato `15606207565` do job de composição `143481759793`. [GitHub Actions](https://github.com/ViniciusAlvino282/Vinicius-Alvino/actions/runs/46887313426)
- O candidato `43f6cb5aabce36aa14da5e06f4591a0f70342ba1` teve quatro workflows e 13 modos PostgreSQL mais consolidação aprovados. O conteúdo do artefato `15609032830` do job `143497025706` confirmou criação, revogação, REST e perda de resposta após COMMIT. [GitHub Actions](https://github.com/ViniciusAlvino282/Vinicius-Alvino/actions/runs/46891640958)
- Em laboratório, a transição pública operacional passou a conferir novamente o vínculo para `autorizar` e `iniciar`. O ensaio usou um lease válido persistido antes da revogação. As duas chamadas posteriores foram recusadas e preservaram os marcadores. O caminho de retorno continua vinculado à credencial registrada para recuperar tentativas em curso.
- Reivindicar notificações operacionais e registrar o início do envio agora também exige o vínculo ativo. O ensaio passou com 4, 5 e 6 tentativas e um limite do bot de 3. Apenas a operação de 4 tentativas recebeu o lease, com incremento a 5. A revogação recusou o início com lease válido. Os dois wrappers preservam assinatura, proprietário e ACL e usam o escopo operacional da função privada.
- O candidato `12294a2aca15f11222206dd2d8a6cb0baa94f5ac` aprovou os quatro workflows, os 13 modos PostgreSQL e a consolidação. [GitHub Actions](https://github.com/ViniciusAlvino282/Vinicius-Alvino/actions/runs/46893756509)

## Criação, recuperação e Central de Operações

- A política aprovada usa `configuracoes_bot.limite_tentativas` para criação, com padrão 3 e faixa 1–10. `tentativas_externas` contabiliza o início autorizado de forma atômica, por operação, e o limite considera o histórico da turma no mesmo escopo. O contador legado de reservas fica disponível. A simulação lê a configuração de um bot sintético desvinculado da operação real. Notificações conservam o teto de cinco.
- O reagendamento técnico aguarda um minuto depois de falha anterior ao marcador. Falhas internas consecutivas têm um limite separado, com o mesmo valor configurado. Essa política conserva o orçamento de chamadas externas e impede que uma sequência de reservas com falhas se repita indefinidamente.
- O modo `--integracao-composicao` passou localmente com 18 fronteiras de criação, lease incorreto, expiração antes e depois do início, concorrência pelo marcador, revogação antes do início e repetição após COMMIT. A perda da resposta do marcador deixou uma tentativa e zero efeitos. Depois do reinício do transporte, a consulta sem prova preservou a operação indeterminada. Em inclusão, o mesmo efeito permaneceu disponível no transporte reiniciado. O teste de revogação em três conexões cobriu reivindicação, autorização e início da inclusão.
- A consulta administrativa expõe apenas a projeção de operações esgotadas, indeterminadas e falhas definitivas reconhecidas. O PostgREST real e descartável retornou 200 para administrador e operador no RPC e no snapshot. Foram cinco respostas negativas esperadas para ausência de bearer, assinatura incorreta, expiração, perfil ausente e limite de consulta inválido.
- A branch Appsmith usa a base de desenvolvimento `87e2b68fd0c7ff884c0bbbec3390e0ce3356f45c`. O commit `84fdc380b21f75484dffc2f2474f43654ccaddd3` exibe a fila no snapshot autenticado e corrige uma asserção de navegação que já falhava na base. Os 56 testes Node passaram. O workflow existente não dispara nessa branch. [Commit Appsmith](https://github.com/ViniciusAlvino282/plataforma-crm-appsmith/commit/84fdc380b21f75484dffc2f2474f43654ccaddd3)
- Os comandos dos quatro workers em `INTEGRACAO` usam `INTEGRACAO_EXECUCAO_ID`, a origem loopback autorizada e a conta dedicada do laboratório. Inclusão, remoção e criação exigem transporte simulado. A criação usa journal próprio da execução. Os quatro testes de subprocesso exercitam o cliente Auth real contra uma ponte HTTP de testes e impedem a importação do transporte operacional.
- O runtime Appsmith CE `v2.7.2` importou duas páginas, 106 ações e cinco coleções em um workspace descartável. GoTrue `v2.198.0` emitiu os JWTs sintéticos e PostgREST `v14.18` executou as RPCs no PostgreSQL descartável. A importação reescreveu os destinos Supabase para o gateway isolado. No navegador, administrador e operador abriram a Central e viram os três estados e o valor `3 / 3`, sem campos de credencial ou lease.
- Pelo executor de ações da cópia publicada localmente, cada perfil fez login e consultou a Central com HTTP 200 no backend. A consulta de usuários retornou 200 para administrador e 403 para operador. O operador solicitou reinício de um bot de fixture, recebeu 403 ao tentar decidir e o administrador registrou a decisão `rejeitada`. Não houve reinício operacional.

### Reprodução do runtime Appsmith local

1. Iniciar `appsmith/appsmith-ce:v2.7.2` em um container descartável chamado `magika-appsmith-h1-runtime`, com porta `80/tcp` publicada apenas em loopback e volume próprio em `/appsmith-stacks`.
2. Rodar `node database/tests/run_catalogo_crm_etapa14.mjs --integracao-appsmith-runtime`. O processo monta PostgreSQL, GoTrue, PostgREST e gateway isolados. A linha `APP_H1_FIXTURES` indica o arquivo temporário das contas sintéticas. O prazo padrão é 900 segundos e pode ser ajustado de 1 a 3600 segundos por `MAGIKA_APPSMITH_H1_SEGUNDOS`.
3. Rodar `node database/tests/validar_appsmith_runtime_etapa15.mjs <checkout-codex/homologacao-tecnica-h1> <arquivo-APP_H1_FIXTURES>`. O comando usa a instância local pelo nome do container, importa uma cópia separada e valida no modo publicado local. As credenciais sintéticas ficam em arquivos temporários e fora dos resultados.

## Pacote candidato

- `node database/admin/etapa15/gerar-pacote-operacional.mjs <diretório-vazio> --composicao-h1` gera SQL bloqueado e manifesto com 42 etapas, hashes SHA-256 e normalização UTF-8/LF. O SHA-256 do SQL ensaiado é `d8160c8e1672c616454be4cb1b6b2a4feb2d62a7fe45a173a4793512e80ff4f9`.
- `node database/tests/run_catalogo_crm_etapa14.mjs --ensaiar-reversao-candidata <evidência.json>` passou com falha injetada antes da proposta de consultas CRM, rollback de papéis e esquema, equivalência entre catálogos integral e sequencial e preservação das 22 operações originais nas duas aplicações. A normalização de finais de linha fez a reversão legada passar também em Windows.
- Uma criação indeterminada gravada depois do COMMIT permaneceu com uma tentativa registrada após restaurar as definições anteriores da reserva e do marcador. A comparação em conexões independentes confirmou dados idênticos, ACLs, proprietários e contratos restaurados. O ensaio preserva a coluna de contagem.

## Portões de implantação

A homologação usa PostgreSQL e WhatsApp simulados. O preflight remoto efetivo, a versão visual final do Appsmith, os consumidores externos, o pareamento, o WhatsApp real e a autorização explícita de implantação permanecem pendentes. Os candidatos seguem em `database/admin/etapa15` com guard de laboratório.

## M08 — Homologação operacional

Use o [executor local](../../tests/run_catalogo_crm_local.ps1) com `-ListarModulosOperacionais`, `-ModuloOperacional crm,comercial,workers` ou `-Modo <cenário>`. Passe `-Listar` junto a `-ModuloOperacional` para conferir a seleção, inclusive a remoção de modos repetidos. O executor roda sequencialmente em Docker local e grava SHA, estado da árvore, módulos, modos previstos, duração, contagem, conclusão e falhas em `resultado.json` na pasta de logs externa. O ensaio em navegador usa uma cópia Appsmith isolada com evidência própria.

A seleção conjunta dos três módulos retornou sete modos distintos. O teste novo de cursos passou em 104,87 s com `integracao-appsmith-runtime` na árvore de trabalho baseada em `2c0bdd4`. O log registra cadastro, edição, releitura e recusa sem sessão para administrador e operador, além da limpeza da rede e dos arquivos sintéticos. Evidências em `C:/Projetos/Magika-CRM/logs/catalogo-local-20261203-135936-c5a910c8`.

| Módulo | Evidência automatizada e critério de aceite | Limite da cobertura |
|---|---|---|
| CRM administrativo | `integracao-appsmith-runtime` cobre autenticação, dashboard, refresh, logout, validade, revogação, Central e operações de curso para ambos os perfis. `ensaiar-pacote-crm` cobre ações inventariadas, permissões, configurações, notificações, prazos, auditoria e isolamento. Os dois perfis receberam `403/42501` ao tentar gravar diretamente em alunos, turmas, matrículas e pagamentos. | O [inventário Appsmith](appsmith-queries-consolidado.json) identifica ações de escrita de curso. Cadastro e edição de alunos e turmas, registro de pagamento, ativação manual de matrícula e solicitação manual de remoção requerem identificar uma ação e contrato autorizados no consumidor efetivo. |
| Comercial | `integracao-composicao` parte de aluno, curso, turma, matrícula e pagamento sintéticos e acompanha a concessão pelo worker, renovação vigente e após vencimento, remoção automática e compensação. Confere pagamento pendente, aprovação repetida, replay do vencimento e preservação dos períodos e pagamentos. `ensaiar-workers-candidato` cobre a remoção enfileirada e as regras de reinserção, incluindo recusa fora da vigência. `concorrencia-renovacao` cobre a disputa. | Provisionamento e pagamentos sintéticos usam fixtures no banco. A ação administrativa que inicia esses fluxos e o pedido manual de remoção dependem do contrato do consumidor efetivo. |
| Workers | `integracao-composicao`, `ensaiar-workers-candidato`, `concorrencia-correlacao` e `concorrencia-compensacao` cobrem criação, inclusão, remoção, notificações, filas, reservas, tentativas, recuperação, quarentena e efeitos indeterminados. A integração Appsmith Runtime valida quatro vínculos dedicados e recusa após revogação. | O efeito de transporte real e a versão dos consumidores ativos exigem validação externa. |

### Roteiro visual e externo

| Ambiente | Execução e condição de aceite | Autorização |
|---|---|---|
| Cópia Appsmith local, computador e celular | Reuse o passo de importação acima e `validar_appsmith_navegador_pos_h1.mjs`. Em ambos os perfis, confirme login, dashboard, Central, notificações, prazos, mensagens de erro, logout e recarga. Use os dois tamanhos do ensaio de navegador. Para ações de cadastro ou edição disponíveis, confirme feedback, persistência por releitura e ausência de transbordamento que impeça agir. | Contas e registros sintéticos no laboratório. |
| Appsmith publicado | Identifique versão, tipo de chave, URL autorizada e ações de cada perfil. Em desktop e celular, confira dashboard, navegação e retorno, tema claro/escuro, tabelas, modais e formulários. Os controles principais devem permanecer alcançáveis, com mensagens de validação e sem conteúdo operacional cortado. Valide login, recarga e logout, configuração e auditoria, feedback e persistência das mutações permitidas e recusa das demais. Registre a origem autorizada dos fluxos de aluno, turma, pagamento, matrícula e remoção manual. | Acesso e escopo específicos para validação da publicação, contas de teste e dados sintéticos. |
| Consumidores externos | Identifique produtor, identidade, fila, escopo, contrato e mecanismo de drenagem. Reconcile operações pendentes com o inventário aprovado e registre evidência de encerramento dos ciclos antes de uma troca. | Acesso aos consumidores efetivamente utilizados. |
| WhatsApp real | Siga a [janela controlada de transporte](contrato-transporte-notificacao.md#ensaio-externo-controlado-para-uma-janela-futura). Correlacione tentativa, destinatário consentido e observação independente. Pare diante de divergência, duplicidade ou efeito inconclusivo. | Janela explícita, contas consentidas e sessão exclusiva. |
| Destino e segurança | Use o [procedimento vigente pós-H1](procedimento-implantacao-seguranca.md#procedimento-vigente-pós-h1). Confirme o preflight read-only, identidade TLS e referência revisada. Registre pendências de credenciais por canal restrito. | Autorizações próprias para preflight e tratamento de credenciais. |

## Evidências da retomada

- Os quatro workflows do backend em `12294a2aca15f11222206dd2d8a6cb0baa94f5ac` passaram. A execução PostgreSQL inclui os 13 modos e a consolidação. [CI PostgreSQL](https://github.com/ViniciusAlvino282/Vinicius-Alvino/actions/runs/46893756509)
- A regressão Node do checkpoint aprovou 281 testes, com dois casos condicionais ignorados. A composição local incluiu reconciliação por ausência conclusiva com limite esgotado e preservação da contagem.
- No executor do Appsmith local, cadastro e edição do bot sintético retornaram HTTP 200 para administrador e HTTP 403 para operador.
- A inicialização histórica atribui uma unidade por operação com marcador de início ou resultado de reconciliação. Uma linha com vários inícios pode subestimar o consumo. Uma linha com resultado de reconciliação sem início demonstrável pode superestimá-lo. Esses casos podem liberar uma chamada extra ou bloquear uma chamada ainda disponível. A contagem histórica exata segue pendente de evidências sobre a origem e a cardinalidade desses registros.
- A recuperação integral do pacote após uso operacional segue pendente. A reversão já ensaiada cobre as definições específicas da criação e a preservação da respectiva contagem.
- A auditoria da rotina `gerar_notificacoes_automaticas()` confirmou o proprietário `magika_executor_notificacoes`, `search_path` vazio e ausência de EXECUTE para `anon` e `authenticated`. O executor tem seis funções efetivas e carece de CREATE nos dois schemas auditados. A rotina indireta `processar_acessos_vencidos()` executa com privilégios do chamador e filtra registros do escopo operacional. O papel `service_role` ainda executa a geração. A migração dos entrypoints operacionais permanece aberta.
- O fluxo legado de ausência conclusiva limpa `chamada_externa_iniciada_em` e guarda `resultado.reconciliacao`. A reserva seguinte insere outra operação. Para linhas que seguiram esse fluxo, a reconciliação recupera a evidência do início anterior e a nova linha registra separadamente a próxima tentativa. Ainda é preciso reproduzir linhas históricas de origens excepcionais antes de fechar o backfill.
- No checkpoint publicado `4ba49fda5a0b7e5f1daca443dc822a1fbd86fecb`, a composição local terminou com código 0. O GitHub reportou três workflows aprovados. [Assinaturas](https://github.com/ViniciusAlvino282/Vinicius-Alvino/actions/runs/46954719040) · [Windows](https://github.com/ViniciusAlvino282/Vinicius-Alvino/actions/runs/46954718823) · [Criação de grupos](https://github.com/ViniciusAlvino282/Vinicius-Alvino/actions/runs/46954718870)

## Validação do histórico excepcional

O ensaio injecta cinco operações sintéticas antes de executar, em uma transação revertida, o SQL real do candidato. Cinco reservas sem marcador valem zero. Cinco reservas com um marcador valem um. Um recibo legado de ausência conclusiva preserva a unidade quando o marcador foi limpo. Marcador e recibo juntos continuam valendo uma unidade. Consulta inconclusiva sem marcador vale zero. Na regra anterior, o último caso recebia uma unidade.

A evidência permite recuperar uma tentativa por linha. Dados excepcionais com mais de um início em uma única linha exigem uma trilha que preserve esses eventos. O contador legado de reservas permanece impróprio como substituto. Nenhum histórico remoto foi consultado ou modificado.

O levantamento do modo operacional encontrou duas dependências para a troca de credencial. As RPCs de reivindicação e início de notificações preservam a ACL de serviço no candidato e as três finalizações ainda dependem da combinação de worker e lease. Inclusão, remoção e criação também usam leituras PostgREST diretas na execução e recuperação. O aceite requer substituir esses acessos por projeções restritas, além de autenticar o processo com o UUID de worker cadastrado no vínculo.

## Identidade operacional e histórico indeterminado

O candidato exige autenticação e vínculo ativo ao reivindicar, iniciar e finalizar notificações. As cinco RPCs aceitam o papel autenticado com o vínculo correto e conferem o lease nas transições. As três finalizações conservam os critérios de fase da fila. A geração automática de notificações mantém seu contrato anterior. A regressão checou a ACL, a projeção de participação, o titular, outro usuário e lease incorreto.

O processo de notificações usa SUPABASE_URL, SUPABASE_PUBLISHABLE_KEY, WORKER_AUTH_EMAIL, WORKER_AUTH_PASSWORD, WORKER_OPERACIONAL_ID, WORKER_BOT_ID e WORKER_SESSAO_ID. A validação do vínculo precede o carregamento do transporte. O teste HTTP local comprovou o envio da sessão do usuário e a recusa quando o vínculo falha. Inclusão e remoção passaram a usar uma projeção vinculada à sua operação e lease. A migração de suas credenciais e os serviços de criação e recuperação seguem pendentes.

O candidato mantém sem débito as linhas excepcionais sem evidência confiável e bloqueia novas reservas e chamadas externas no mesmo escopo quando há recibo ambíguo ou estado de criação incompatível com a falta de início. A fixture exercitou ambos os bloqueios com dados descartáveis. A consulta de futuro preflight está em database/admin/etapa15/preflight-historico-criacao.sql. Ela lista IDs e causas candidatas à análise, sem executar RPCs ou consultar dados remotos nesta etapa. Evidência perdida não pode ser inferida somente pelo contador legado.

A variante candidata atual de 42 etapas tem SHA-256 ba30a7c185696e0db2661753b3bd9ffe775a7961c5bb11861d54478e0c5055d1. O hash anterior registra uma variante já ensaiada.

Na criação de grupos, o repositório consulta o grupo da turma por uma projeção autenticada. A leitura da correlação exige o lease vigente e precede o marcador de início. O ensaio local comprovou a projeção, a ausência de grupo e a recusa de lease incorreto. A leitura da ferramenta de recuperação e as demais RPCs do processo de criação ainda precisam migrar antes da homologação do entrypoint.

A variante com as duas novas projeções tem SHA-256 3e1973f829b505d78ba10c11c53aa1ee0baace3b526cf34d9a2c310ecbc57260.

## Workers operacionais, Appsmith e recuperação integral

Os quatro entrypoints operacionais usam chave publicável, credenciais Auth dedicadas e UUID de worker persistente. Inclusão, remoção e criação usam uma RPC com operações enumeradas. O candidato retira EXECUTE de 25 assinaturas legadas dos papéis da API. As validações de fase e contratos seguem nas rotinas de origem. A reserva persiste a identidade junto ao lease. Retornos de mutações já iniciadas e a recuperação de criação admitem o titular original após revogação, sujeitos às transições e provas do banco. Registros legados anteriores à atribuição da titularidade exigem uma estratégia administrativa de recuperação homologada.

O PostgreSQL descartável executou as reivindicações de inclusão e remoção, a reserva e o marcador de criação pelo papel autenticado. Os ensaios confirmaram recusa de lease incorreto, revogação antes do início, leitura de evidência pelo titular revogado e recusa da mesma leitura para outra conta. Uma sessão GoTrue e PostgREST real para cada finalidade confirmou o vínculo e a recusa após revogação. Quatro subprocessos executaram o modo operacional em loopback com o módulo de transporte substituído, até consultar fila sintética sem mutação. A regressão Node retornou 286 aprovados, zero falhas e duas omissões por dependência de fixture. O subprocesso de notificações também passou pelo fluxo completo de falha, efeito persistido e reinício. Os ensaios subsequentes cobriram também esses três subprocessos no modo operacional.

No Appsmith CE publicado apenas localmente, administrador e operador consultaram solicitações de reinício e sessões de bot e salvaram preferências pessoais. Parâmetros do bot e parâmetros gerais foram gravados pelo administrador e recusados para o operador. A consulta de auditoria e a alteração de acesso ficaram restritas ao administrador. Depois da desativação sintética do operador, o JWT anterior recebeu 403 no snapshot. As ações foram executadas no próprio Appsmith, usando os serviços isolados.

O pacote bloqueado de 43 etapas passou em aplicações sequencial e integral e no rollback de falha intermediária. SHA-256 f981ad205ea0a84d30c176d5237cff459dcda2d6529bed95f00d0865ff7ee954. A recuperação integral foi ensaiada sobre o banco descartável após uma inclusão interrompida com efeito externo simulado gravado. O dump completo restaurado em outro banco coincidiu com o original nos dados e no catálogo, inclusive períodos, tentativas, operações indeterminadas, efeitos, proprietários e ACLs. A origem foi preservada. Essa estratégia restaura o estado pós-uso em clone. A ativação de uma restauração sobre um destino real exige autorização e validação de corte futuras.

A matriz Appsmith executou todas as 24 ações Q_Config importadas. O ensaio validou gravação e pré-visualização de modelos, consulta ao histórico, ativação restrita, parâmetros, auditoria e as ações de acesso e reinício já cobertas. A lista executada é comparada automaticamente com as ações disponíveis na exportação, pelo executor do Appsmith, sem publicar em produção.

A notificação sintética teve uma falha temporária antes do marcador. O reagendamento no laboratório não produziu efeito. Uma nova instância persistiu o marcador e o transporte simulado gravou um efeito antes de encerrar o processo. O terceiro subprocesso, após a expiração induzida do lease, marcou a fila como resultado indeterminado e preservou a contagem e o efeito único. A prova usa GoTrue e PostgREST reais isolados, e o processo carrega somente o transporte injetado pelo ensaio.

## Fechamento técnico em laboratório

A inclusão e a remoção sofreram falhas temporárias antes da mutação. Novos processos confirmaram um único efeito persistido em cada operação. A repetição dos comandos após conclusão não voltou a alterar o grupo. A criação individual e a múltipla confirmaram grupo e participantes. Uma interrupção após persistir o efeito manteve a criação indeterminada após reinício. Em outra criação múltipla, a ferramenta dedicada recuperou a prova pelo journal após revogação e concluiu a operação sem emitir nova chamada externa.

A confirmação múltipla faz uma primeira concessão interna para participantes já observados no grupo. Essa transição exige a mesma turma, grupo, matrícula, pagamento, participante, titular e lease da criação. O worker de criação continua impedido de chamar a entrada de inclusão como se tivesse vínculo de inclusão. A reconciliação múltipla atualiza o lease junto à titularidade, preservando o registro de quem iniciou e a contagem externa. Em três conexões, a revogação não confirmada bloqueou o início pela RPC dedicada. Depois do COMMIT da revogação, o início retornou 42501 e o marcador ficou ausente.

O SHA-256 do pacote candidato final bloqueado de 43 etapas é dbb034e4ddaf55a98da92b0d5e32328e384adcb28cdd4699586d4c594b428626. A recuperação pós-uso foi homologada por restauração integral em clone e comparação de catálogo e dados. A substituição de destino real continua fora do escopo deste aceite.

Históricos ambíguos continuam sem contagem presumida e bloqueiam nova mutação. Operações antigas sem titularidade operacional demonstrável continuam preservadas e inacessíveis pela ferramenta dedicada. Eventual recuperação ou atribuição nesse caso depende de evidência e autorização administrativas específicas para a operação, fora da execução em laboratório. O preflight remoto ficou preparado e sem execução.

A preparação pós-H1 usa a branch codex/preparacao-implantacao-pos-h1, partindo de efc7a26e8a00aea1c788695bf69b758cb3ad0f54. Detalhes vigentes em procedimento-implantacao-seguranca.md. A preparação preserva o hash H1 e mantém NO-GO.
