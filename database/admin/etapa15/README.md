# Etapa 15 — Reconciliação de migrations

**Status em 01/12/2026 — aceite pendente.** A recuperação do histórico, a comparação integral e as provas de divergência estão concluídas. A homologação da sequência integral depende de uma base inicial verificável.

## Inventários e integridade

- Base GitHub `7f818849ee773f5c7c64e4349439debec5ec01f9`, branch `codex/continuidade-etapa14`. A [árvore completa](arvore-github.json) registra 248 entradas rastreadas, com caminho, modo e objeto Git. Foram lidos os blobs originais dos 45 arquivos de migrations.
- O Supabase retornou 58 registros, com os arrays `statements` preservados por versão e 442.520 bytes no total quando unidos com LF. Os 58 tamanhos e MD5 coincidiram com o [inventário anterior](inventario-remoto.json). A [matriz de comparação](comparacao.json) inclui SHA-256, versões, nomes e os itens sem correspondência.
- Nenhuma versão coincide. Nove nomes coincidem, com sete SQL idênticos byte a byte e duas divergências. Sobram 49 registros remotos e 36 arquivos locais sem correspondência por nome, versão ou pelo conteúdo segundo a normalização aplicada. Esses arquivos exigem conferência por objeto e efeito antes de qualquer plano de implantação.
- Os arrays originais foram mantidos na pasta local `etapa15-privado`, fora do repositório, porque incluem um identificador operacional de grupo. Os hashes e o código de reprodução permitem verificar os extratos sem publicá-los.

## Reprodução e regressão

| Ensaio | Resultado observado |
| --- | --- |
| Histórico remoto, na ordem das 58 versões | Três migrations concluídas. A quarta, `20261115000058`, parou com `42P01` ao referenciar `public.operacoes_grupo_whatsapp`. |
| Árvore local, na ordem dos 45 arquivos | A primeira, `20261116210000`, parou com `42P01` pela mesma relação ausente. |
| Backfill sobre o snapshot de testes, com vínculo inicialmente inativo | A variante local `20261117220000` reativou o vínculo. A variante remota `20261119224344` preservou o vínculo inativo. |
| Renovação sobre o snapshot de testes, somente com vínculo ativo na relação de turmas | A variante local `20261117235959` criou o pagamento na transação de teste. A variante remota `20261119224350` recusou com `P0001` porque `grupos_whatsapp.turma_id` estava vazio. |
| Regressão SQL da branch com snapshot e fixtures | 63 arquivos SQL executados com sucesso até `cleanup_legacy_grupo.sql`. |
| Regressão JavaScript da branch | 183 aprovados, 0 falhas, 2 testes de concorrência opt-in pulados na suíte padrão. O resultado é da execução com acesso ao loopback dos simuladores. |
| Reconstrução do catálogo CRM e contratos da Etapa 14 | 37 relações, 375 colunas, 169 constraints, 94 índices, 14 triggers e 91 rotinas reproduzidos nos campos exportados. Contratos CRM, ACLs, RLS e concorrência administrativa com a proposta revisada passaram em execução separada. A concorrência de renovação opt-in ficou fora desta rodada. |

Os resultados dos quatro ensaios de reprodução estão em [reproducao.json](reproducao.json). O [diff textual](../divergencias-migrations-20261201.md) também registra mudanças de produto inativo, seleção de turma e filtro de grupo na confirmação. Os ensaios A/B acima cobrem os dois comportamentos descritos na tabela. A regressão SQL usa o estado reconstruído do snapshot de 17/11 e valida o caminho local de evolução a partir desse ponto.

O [catálogo remoto consultado em leitura](catalogo-remoto-alvo.json) confirma `produtos`, `operacoes_grupo_whatsapp` e as constraints de produtos, matrículas, pagamentos e operações. O [catálogo estrutural da Etapa 14](../catalogo-crm-20261201/README.md) documenta também colunas, índices, triggers e rotinas. Nenhum dos snapshots estabelece a estrutura exata anterior à quarta migration de 15/11.

No catálogo vigente, `registrar_renovacao_acesso(uuid,uuid,uuid,text,text,text)` e `confirmar_inclusao_grupo_whatsapp(uuid,uuid,uuid,text,jsonb)` referenciam `turmas_grupos_whatsapp` diretamente e não contêm a expressão `v_grupo.turma_id`. Os MD5 de `pg_get_functiondef` são, respectivamente, `fe3cb72498be842fab65597a4518e30e` e `4e07cb19861e92b103419c50d6b3f74f`. Essa verificação do código vigente ajuda a evitar a reaplicação das variantes históricas. A equivalência funcional do estado remoto completo continua pendente.

## Repetir em ambiente isolado

Para recuperar cada lote, execute a consulta abaixo em sessão autorizada do Supabase. Use intervalos pequenos e grave o array JSON `statements` de cada linha como `<versão>.json` em uma pasta privada.

```sql
BEGIN READ ONLY;
SELECT version, statements
FROM supabase_migrations.schema_migrations
WHERE version BETWEEN '<primeira versão>' AND '<última versão>'
ORDER BY version;
ROLLBACK;
```

Na raiz do repositório, informe o caminho da pasta de extratos. Use uma instância PostgreSQL 17 nova. O contêiner abaixo não publica portas e guarda os dados em memória.

```powershell
node database/admin/etapa15/comparar.mjs <pasta-dos-extratos>
docker run --pull never --detach --rm --network none --tmpfs /var/lib/postgresql/data --name magika-etapa15-pg -e POSTGRES_HOST_AUTH_METHOD=trust postgres:17
docker exec magika-etapa15-pg pg_isready -U postgres
node database/admin/etapa15/reproduzir.mjs <pasta-dos-extratos> <arquivo-de-evidencia.json>
docker exec magika-etapa15-pg createdb -U postgres regressao_etapa15
./database/tests/run_regressao_local.ps1 -ContainerName magika-etapa15-pg -DatabaseName regressao_etapa15
npm test
node database/tests/run_catalogo_crm_etapa14.mjs
docker stop magika-etapa15-pg
```

## Condições para o aceite

1. Recuperar o DDL ou backup verificável anterior a `20261115000058`, incluindo a definição de `public.operacoes_grupo_whatsapp` e demais dependências preexistentes. Registrar a proveniência e repetir a sequência remota com parada no primeiro erro.
2. Mapear o efeito dos 36 arquivos locais e dos 49 registros remotos sem par para distinguir precedência, substituição posterior e alterações ainda necessárias. Validar o resultado por catálogo, incluindo funções, índices, constraints, triggers, RLS e privilégios.
3. Fixar a regra de negócio para vínculos inativos e grupos com vínculo canônico. Se o catálogo vigente exigir correção, preparar uma migration incremental em revisão e repetir os testes de concessão, renovação, reentrada e concorrência. A implantação exige sequência reproduzível, regressão aprovada e revisão do plano.

A auditoria preservou a `main` e usou somente leitura no Supabase. Nenhum teste usou WhatsApp real. `INTEGRACAO` continua bloqueada.
