# Revisão estática de runners e dependências — 01/12/2026

Base: 9f5f4863e6754153d43d6a873e37f44bfdcadcf8. Sem execução PostgreSQL, sem mudanças remotas.

## Dependências da sequência operacional
Onze migrations lidas, 38 nomes distintos declarados por CREATE/CREATE OR REPLACE de função/tabela/view (não inclui RENAME, sobrecargas nem índices). Referências lexicais:
- 20261126121000 depende dos participantes e reservas múltiplas de 20261120121000.
- 20261126122000/123000 dependem de fuso_renovacao_grupo_whatsapp de 120000; confirmação de inclusão redefinida.
- 124000 referencia participantes, cálculo e bloqueio de renovação de 123000 e fuso de 120000.
- 125000 referencia primeira_concessao_operacional e pn_cadastrado_elegivel de 124000 e cálculo de 123000; os nomes reconciliar_remocao_grupo_whatsapp_legado e reconciliar_inclusao_grupo_whatsapp_legado são criados por ALTER FUNCTION RENAME TO na própria migration, não dependências externas faltantes por si.
- 126000 depende dos participantes de 20121000; 127000 depende da proteção de correlação de 126000.
- 128000 redefine elegibilidade, confirmação, reivindicação e reconciliação, usa helpers de 120000, 123000, 124000 e 125000.
Não constitui grafo transitivo completo: ainda validar objetos externos contra catálogo por assinatura, DDL de colunas, ordem de redefinições, SQL dinâmico e dependências não qualificadas. Não reaplicar histórico no remoto.

## Contratos e testes
contratos_workers_etapa15.mjs e preflight-contratos-workers.sql cobrem 9 assinaturas, tipos de retorno e ACLs, inclusive as 5 identificadas. ensaiar_candidato_workers_etapa15.mjs aplica 11 migrations e contém 18 negativas 42501, 8 scripts de fixtures/testes e prova de contenção de reserva. Não comprova nomes e defaults dos parâmetros no preflight; incluir verificação pg_get_function_arguments/pg_get_function_identity_arguments, nomes dos argumentos REST, retornos JSON por cenário, e permissões com identidade legítima. Validar preflight para resultados AUSENTE e OK, bem como divergências simuladas. 
Runners renovação/compensação/correlação comprovam contenção via pg_blocking_pids, não apenas sleep. Compensação verifica pagamento concorrente e unicidade; correlação verifica persistência única e ausência de períodos/grupos prematuros. Revisar ciclo de vida de subprocessos: rejeição de consulta pendente deve ser tratada imediatamente, limpeza não deve mascarar erro original, timeouts precisam terminar processos e aguardar saída. Correlação usa spawnSync sem timeout local e encerrar sem assert de exit code; há timeout externo de 180s no runner candidato, que não substitui limpeza explícita. Adicionar testes de timeout/erro/encerramento.

## Runner de catálogo
Docker com nome e banco aleatórios, porta loopback, PostgreSQL 17, finally encerra cliente e container, psql ON_ERROR_STOP. Autenticação trust restrita ao laboratório: não considerar equivalente à produção; avaliar credencial aleatória e evitar outras conexões locais. Falha/timeout do docker run pode deixar recurso criado antes de iniciado=true; testar cleanup por nome/ID e registrar falha de limpeza sem mascarar erro primário. O modo preflight usa if separado e cai no else que executa contratos CRM/índices; separar explicitamente os modos, se a intenção é preflight isolado. Validar modos desconhecidos, fail-fast e cleanup em falha de inicialização.

## Isolamento
isolamento_cruzado_etapa15.sql verifica titularidade, escopos distintos, lease e worker, comparação de estado antes/depois; isolamento_jwt_crm_integracao_etapa15.sql cobre admin/operador, identidade técnica e JWT anterior simulado. proposta-isolamento-crm-integracao.sql exclui toda identidade técnica cadastrada, inclusive desabilitada, da função perfil(); isso é decisão de política a validar com negócio. Não equivale a teste de GoTrue/PostgREST. Ampliar comparações a auditoria, filas e efeitos relacionados; validar acesso legítimo e revogação real em ambiente descartável.

## ACL, Appsmith e CI
Refinar ensaios existentes: preferir allowlist comprovada a materializar grants PUBLIC para todos os roles; comparar privilégios efetivos de todos os consumidores antes/depois e checar DML, TRUNCATE, EXECUTE e grants indiretos. Não executar no remoto. Appsmith: inventário parcial previamente versionado de 32 ações; nesta rodada não foi possível obter árvore completa da aplicação pelo conector, não se confirma deploy ou datasources órfãos. CI: status e runs filtrados por PR de 9f5f486 vazios; nenhum dos 11 modos pode ser marcado aprovado com base nessa consulta. Não houve execução dinâmica nesta rodada. Preservar main, remoto, WhatsApp e bloqueio INTEGRACAO.
