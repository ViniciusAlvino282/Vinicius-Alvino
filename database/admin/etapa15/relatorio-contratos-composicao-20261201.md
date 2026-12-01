# Etapa 15 — revisão de contratos e composição (01/12/2026)

## Evidência executada
Node v22.16.0: node --test test/*.test.js no diretório isolado de homologação contendo SOMENTE contratosIntegracaoEtapa15.test.js e sqlAtomicoEtapa15.test.js. Resultado: 42 testes, 42 aprovados, 0 falhas, 0 ignorados. Não equivale à suíte completa do repositório.
Hashes Git verificados contra os arquivos remotos:
- contratos-integracao.json: c75e463bd43cfb69c3997d883feef00d27aa2468
- contratos_integracao_etapa15.mjs: 58e4c3b7e79378992be5eb2439f57d0c04cfa088
- contratosIntegracaoEtapa15.test.js: dca2354f396232d9062bd2d4f0b98b77bef4547f
- sql_atomico_etapa15.mjs: 42cae66a2cd94663e1f0da5cab2b893ebbc0d29c
- sqlAtomicoEtapa15.test.js: 7e977432b182e4fcb4ce86a914fec8ea7cae3448

## Alterações
- f3b4741/d137cc2/95de786: valores default de 13 argumentos opcionais, comparação conservadora das expressões simples, três negativas.
- 3751309: HBA restrito à origem TCP observada, recusa de replicação, backup individual e verificação de reload.
- 378df33: negativas adicionais de escopo, identidade, worker e lease, controle idempotente e comparação do estado.
- 5bc892e/4f1e571/618f298: extração do delimitador de transação, prefixos de comentários, oito testes.
A função sqlAtomico não é parser SQL geral: não certifica ausência de COMMIT interno, nem aceita arbitrariamente todos os formatos de delimitadores. A comparação dos defaults não interpreta expressões complexas com vírgulas; requer revisão se o catálogo mudar.

## Pendências
- PostgreSQL e Docker não disponíveis neste ambiente (command -v não localizou psql, postgres, initdb, docker). Não executados: contratos reais, composição, HBA, isolamento cruzado, revogação de sessão. Confirmar forma canônica de pg_get_expr e tipos de catálogo no laboratório.
- Origem TCP observada precisa ser confirmada também para o simulador; verificar replicação e conexões alternativas no ensaio descartável, restaurar HBA e verificar remoção de credenciais e clone.
- Suíte completa dos workers não executada: somente os cinco arquivos locais de teste e suporte acima, sem checkout completo e dependências. CI hospedada não confirmada.
- Reconciliação: revisão estática das três RPCs anteriormente identificou titularidade administrativa, escopo, prova persistida e vínculo com executor. Pendente ensaio positivo/negativo com provas reais do simulador, operações específicas de inclusão e remoção (não apenas ID de criação), repetição e compensação concorrente.
- Teste cruzado deve ser executado em clone descartável com as fixtures habilitadas; não em produção.
- Nenhum merge, migration remota, WhatsApp real ou liberação de INTEGRACAO. 
