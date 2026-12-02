# Etapa 15 — Procedimento candidato de implantação e reversão

## Variante composta da H1

O [checkpoint da H1](homologacao-tecnica-h1.md) registra as evidências vigentes. Gerar a variante exclusivamente para revisão com `node database/admin/etapa15/gerar-pacote-operacional.mjs <diretório-vazio> --composicao-h1`. O manifesto referencia as 11 migrations operacionais, 25 de integração, duas propostas de isolamento e quatro candidatos de laboratório na ordem ensaiada. Conferir a referência Git e os hashes SHA-256 antes de comparar a aplicação sequencial e integral. O arquivo gerado começa com um bloqueio incondicional.

Antes de preflight remoto, preparar a lista de papéis, ACLs, funções, dependências, consumidores e migrations esperadas para o alvo confirmado. O procedimento de preflight executa comparações somente leitura com TLS e identificação do servidor. Usar a aprovação explícita para qualquer mutação posterior. A referência definitiva e o preflight remoto efetivo permanecem pendentes.

Se a criação já tiver registrado tentativas depois do COMMIT, preservar `tentativas_externas`, as operações e as evidências externas. O ensaio de reversão de definições em banco de origem vazio e a preservação das operações no clone são evidências do laboratório. Validar uma reversão específica com tentativas persistidas antes de autorizar implantação.

Estado: NÃO AUTORIZADO PARA PRODUÇÃO. Referência homologada 3f3db15, CI 46785099003: 13/13 modos, consolidação e quatro workflows aprovados.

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
