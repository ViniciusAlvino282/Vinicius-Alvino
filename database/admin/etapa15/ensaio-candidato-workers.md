# Ensaio operacional candidato — Etapa 15

Base oficial: catálogo de 01/12/2026. Nenhuma conexão ao Supabase remoto ou WhatsApp é necessária.

## Modos
- `node database/tests/run_catalogo_crm_etapa14.mjs --preflight-workers-base`: compara a base e exige ausência das nove RPCs; não aprova operação.
- `node database/tests/run_catalogo_crm_etapa14.mjs --ensaiar-acl-base`: executa os dois ensaios com rollback e recompõe a comparação integral após cada um.
- `node database/tests/run_catalogo_crm_etapa14.mjs --ensaiar-workers-candidato`: restaura a base; aplica onze migrations explicitamente enumeradas em ensaiar_candidato_workers_etapa15.mjs; interrompe no primeiro erro; exige nove contratos OK, 18 negativas de acesso (anon e authenticated); executa fixtures sintéticas e regressões de expiração de lease, reentrada de token, criação múltipla, correlação, renovação e compensação; disputa reserva com dois clientes PostgreSQL e exige bloqueio observado e nenhuma exposição do token.

O workflow homologacao-catalogo-etapa15.yml executa os três modos em jobs separados, com fail-fast desativado. Resultado hospedado não confirmado; código preparado, não homologado dinamicamente nesta rodada.

## Dependências e riscos restantes
A lista de onze migrations é candidata, não delta autorizado para o remoto. O mapeamento transitivo completo dos objetos SQL e chamadas dinâmicas permanece aberto. As regressões históricas podem revelar diferenças de fixtures, catálogo ou contratos; não corrigir por suposição nem ignorar testes falhos. Os ensaios históricos de concorrência de compensação, correlação e renovação utilizam container/nome de banco fixos e não foram adaptados ao runner descartável nesta rodada. O novo teste de concorrência cobre apenas a reserva de criação. Nenhum dos resultados de execução pode ser inferido da publicação do código.

## Evidência de aceite
Registrar primeira falha por migration/teste, ajustar em branch, repetir com base limpa; exigir sucesso de todos os modos antes de propor delta. Não liberar INTEGRACAO nem produção, nem alterar main, histórico remoto ou WhatsApp.