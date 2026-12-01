# Inventário lexical e testes do classificador — 01/12/2026

Referência: d721bd96db5e9046526f881a1f404728da3ec793. Foram recuperadas as 36 migrations candidatas (11 operacionais e 25 de integração), em três lotes de 12, e as 37 relações e 91 assinaturas do catálogo oficial. A classificação lexical foi executada por lotes com as mesmas expressões regulares e precedência do script versionado; os nomes declarados e referências recuperados foram cruzados em ordem, incluindo RENAME. Os nomes relevantes da base e as declarações anteriores foram transportados entre lotes; não houve checkout integral nem execução direta do CLI do inventário sobre o repositório completo.

| Lote | Base | Anterior | Mesma | Posterior | Não localizada | Total |
|---|---:|---:|---:|---:|---:|---:|
| 1 (12) | 107 | 25 | 41 | 0 | 0 | 173 |
| 2 (12) | 95 | 56 | 34 | 0 | 0 | 185 |
| 3 (12) | 61 | 111 | 39 | 0 | 0 | 211 |
| Total | 263 | 192 | 114 | 0 | 0 | 569 |

Contagem de pares migration/nome deduplicados por migration, não de objetos distintos. Nenhuma referência lexical examinada exigiu objeto declarado somente depois ou sem origem; portanto não se observou aresta futura neste modelo. Arestas entre migrations resolvidas estritamente para trás não formam ciclos. Isso NÃO demonstra ausência de ciclos de chamadas entre funções (inclusive na mesma migration), dependências por coluna/assinatura, SQL dinâmico, objetos não qualificados, ordem dentro da migration ou redefinições posteriores. ALTER também conta como declaração no classificador, o que pode ocultar ausência de criação; a base por nome não resolve sobrecargas. Investigar essas limitações em laboratório PostgreSQL e gerar o relatório integral reproduzível antes de considerar dependências transitivas homologadas.

## Testes executados
Node v22.16.0, comando node --test test/dependenciasLexicaisEtapa15.test.js em diretório isolado. 4 aprovados, 0 falhas, 0 ignorados, 95,707703 ms. Blobs verificados por git hash-object:
- database/admin/etapa15/dependencias-lexicais.mjs 00bcbc1b086ac10155906f6564e31f9912de274b
- test/dependenciasLexicaisEtapa15.test.js c89fdb629981efe263dc0d9ed2321fe4c8c332e5
Os 13 testes da rodada anterior constam do relatório evidencias-testes-unitarios-20261201.md; não foram reexecutados nesta rodada. Os quatro novos não executam SQL. Sem alteração remota, main, WhatsApp real ou liberação INTEGRACAO.
