# Parecer técnico interno — Magika CRM — 03/12/2026

**Decisão M07:** homologação técnica interna concluída na referência `2c0bdd40b2a342f3dc81540d08a6b0a08b910cf0`. C2 e D aprovados no escopo laboratorial. **Implantação NO-GO.**

## Referência funcional

- Branch: `fix/preflight-session-pooler`.
- SHA homologado: `01936e3321a6da0614c4d46ed45853077f20c782`.
- CI: cinco workflows aprovados; catálogo PostgreSQL 14/14 e consolidação aprovados (run 47127163261).
- Evidências locais relatadas: 308 testes Node aprovados, zero falhas, dois condicionais ignorados na suíte padrão; ambos os condicionais aprovados separadamente. Concorrência de renovação, integração de identidade e administrador restrito: cada execução com tests 1, pass 1, fail 0, skipped 0.
- Rodada local integral: 14/14 modos PostgreSQL aprovados.
- Logs: `C:/Projetos/Magika-CRM/logs/catalogo-local-20261203-112907-7e539cb4`.
- Candidato bloqueado: 53 etapas; SHA-256 de aplicação `46794e1cfbd3d5fe7db3b186b40b548a7797bc55adffdcdf0621ab75d1ed51d1`. Conferência de 53 hashes e dois artefatos registrada em `C:/Projetos/Magika-CRM/logs/catalogo-c5-20261203-112300`.

## C4 — decisão formal

O artefato de reversão pós-COMMIT do candidato de 53 etapas recusa a operação com SQLSTATE 55000. O controle homologado preserva o estado; seu aceite se limita ao bloqueio preservativo. O rollback transacional por falha injetada foi aprovado. O ensaio de administrador restrito comparou o snapshot de segurança antes e depois da recusa. O clone histórico comparou oito tabelas e o catálogo estrutural, preservando contratos, permissões e registros. Reversões específicas anteriormente homologadas continuam limitadas aos seus respectivos escopos. Mantenha o bloqueio e suspenda os consumidores diante de resultado incerto ou backup anterior à reserva ou sem correlação. Uma compensação de produção exige análise e autorização próprias.

## C2 — ocorrência residual e correção preventiva

Cinco testes unitários do ciclo de vida descartável passaram. No SHA `21c6f5deb22e38cee412d6f15687ebb1d0adc2d0`, passaram `concorrencia-correlacao` (9,07 s) e `integracao-appsmith-runtime` (106,91 s). Foram preservados cinco containers, doze volumes e seis redes preexistentes. Os logs confirmam a remoção dos serviços, da rede do ensaio, dos volumes nomeados e do dump sintético. O inventário de redes confirmou zero redes dos ensaios. Evidências em `C:/Projetos/Magika-CRM/logs/catalogo-local-20261203-134648-a9ac7016`, incluindo `resultado.json` e `redes-atual.txt`.

**Exceção separada.** O volume PostgreSQL anônimo preexistente de 46 MB continua preservado, com origem inconclusiva. A aceitação da limpeza dos novos ensaios cobre a remoção lógica dos recursos identificados. A exceção segue em aberto e fora dos ensaios.

## D — matriz de evidências

| Referência | Evidência |
|---|---|
| `09d1cd8` | PostgreSQL 14/14 e consolidador aprovados no run [47146177907](https://github.com/ViniciusAlvino282/Vinicius-Alvino/actions/runs/47146177907). Referência operacional, estática e Windows aprovados. Criação de grupos reprovada naquela execução. |
| `21c6f5d` | O único arquivo alterado em relação a `09d1cd8` foi `test/recursosPostgresDescartavel.test.js`. PostgreSQL e referência operacional não dispararam; seus insumos são idênticos. Criação de grupos, estática e Windows aprovados neste SHA. |
| `2c0bdd4` | PostgreSQL 14/14 e consolidador aprovados no run [47156210143](https://github.com/ViniciusAlvino282/Vinicius-Alvino/actions/runs/47156210143). Referência operacional, estática e criação de grupos aprovadas. Mudanças funcionais restritas à consolidação de evidências. |
| Consolidador | 11 testes locais, zero falhas. A API identifica a tentativa mais recente de cada job. Os testes cobrem reexecução seletiva, artefato recente ausente ou inválido diante de sucesso anterior, SHA, modo, tentativa, código de saída e conclusão da matriz e dos jobs. |
| Windows em `2c0bdd4` | [Run 47156209794, tentativa 2](https://github.com/ViniciusAlvino282/Vinicius-Alvino/actions/runs/47156209794/attempts/2) aprovado. Na tentativa 1, dois testes expiraram ao chamar `powershell.exe` com `spawnSync`. A reexecução preservou os limites e controles existentes. |

## Portões restantes

**Decisão M08:** aceite visual laboratorial nos quatro cenários do [candidato de correção](homologacao-tecnica-h1.md#revalidação-do-candidato-de-correção). Homologação administrativa parcial. As sete ações manuais seguem ausentes no Appsmith versionado. O [rastreamento](homologacao-tecnica-h1.md#rastreamento-dos-contratos-administrativos) comprova as fronteiras de autorização e registra o que falta para executar cada ação.

1. Identificar o consumidor efetivo e aprovar os contratos de escrita administrativa. Depois disso, implementar e validar cada operação autorizada pela sua interface e pelo endpoint correspondente.
2. Homologar Appsmith publicado, consumidores externos, evidências de WhatsApp em janela controlada e preflight do destino, sob autorizações separadas.
3. Tratar possível exposição de credencial no Trello com autorização apropriada.

Sem autorização para Supabase remoto, Appsmith publicado, WhatsApp real, merge ou implantação. **NO-GO.**
