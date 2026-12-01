# Concorrência, integração e evidências — Etapa 15

Base inicial: 1a80e217d3d987d1492e7d64b03c7d586311396b.
- Três scripts históricos aceitam container e banco descartável explicitamente validados. Mantêm invocação legada. Renovação e compensação aceitam PostgreSQL 17.x.
- Runner: modos concorrencia-renovacao, concorrencia-compensacao e concorrencia-correlacao usam bases independentes, fixtures específicas e timeout de 180 segundos por processo.
- CI: seis modos com fail-fast false, artefato por modo contendo código de saída, SHA e modo; retenção de 14 dias. Não publica logs brutos como artefato.
- Integração: 30 nomes literais localizados nos módulos workersIntegracao, notificacoesIntegracao e controleIntegracao. Todos ausentes no catálogo remoto consultado. Mapeadas migrations de origem no preflight-contratos-integracao.sql; inventário não garante assinaturas finais ou chamadas dinâmicas. Não liberar INTEGRACAO.
- Dependências: inventariar-dependencias-candidatas.mjs gera mapa lexical de objetos e versões; não substitui dependências transitivas reais, referências não qualificadas ou SQL dinâmico.
- Negativas existentes: nove contratos x anon/authenticated = 18; revisão adicional deve cobrir execução por identidade incorreta, execução expirada/revogada, lease vencido, operação alheia, colisão, ausência de efeito externo e compensação duplicada. Parte consta em regressões anteriores, ainda sem confirmação dinâmica.

## Reversão candidata
Em laboratório: capturar schema/data antes da sequência; executar cada migration com parada no primeiro erro; injetar falha após prefixos confirmados e identificar commit efetivo; não pressupor rollback global porque migrations incluem transações próprias. Comparar hashes e verificar retorno da base por restauração em novo banco descartável. Para eventual implantação, exigir backup recuperável e janela autorizada, bloquear workers, validar pré-condições e preparar delta e compensação para cada transformação; se houver dados novos incompatíveis com reversão, não eliminar dados, interromper e seguir estratégia de restauração aprovada. A reversão anterior de quatro migrations não comprova reversão das onze. Não executar no remoto.

## Estado
Implementações versionadas; testes dinâmicos e CI hospedada não confirmados. Conector de runs filtra PR; status combinado e runs vazios não equivalem a falha ou sucesso. Docker e psql não disponíveis neste ambiente de conversa. Não há mudança de main, Supabase remoto ou WhatsApp.
