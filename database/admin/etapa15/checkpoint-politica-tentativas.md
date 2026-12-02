# Etapa 15 — Política de tentativas: checkpoint e contrato candidato

Estado: ensaio experimental homologado; NÃO AUTORIZADO PARA PRODUÇÃO.

## Evidências
- 12699e9: CI PostgreSQL 46792574893, 13 modos e consolidação, incluindo concorrência de reinserção e remoção.
- 131bce7: CI PostgreSQL 46793250912, 13 modos e consolidação, incluindo reagendamento, contador persistido, rejeição de token antigo, ausência de reivindicação de indeterminadas.
- 07baad96d527e8975782fcb52a3d6c51595a07b7: CI 46794386618, quatro workflows aprovados, 13 modos e consolidação. Job ensaiar-workers-candidato 143164719792. Ensaio politica_tentativas_bot_etapa15.sql, guard descartável e ROLLBACK.
- Seis fronteiras específicas (2, 3, 4 tentativas para adicionar e remover; limite 3), quatro negativas de lote; ausência de bot, unicidade V1 e bot desabilitado.
- Correções intermediárias c5cab8c, 32ebc87, 07baad9: âncora SQL, CASE e fixture incompatível com unicidade. Não modificar migration histórica.

## Contrato candidato ainda não implementado
- Preservar magika_v1_um_bot_operacional. Configuracao por bot: limite_tentativas 1..10, padrão 3; intervalo_processamento_segundos não equivale automaticamente ao reagendamento.
- Proposta: identificar explicitamente o bot do processo e validar correspondência com o único bot operacional habilitado; não selecionar silenciosamente um bot diferente nem permitir falsificação por identidade de worker. Definir como vincular identidade do processo aos contratos de autorização já existentes, inclusive wrappers de integração.
- Reivindicações de inclusão/reinserção e remoção, lote e específica: validar limite no mesmo ato transacional de seleção e incremento; impedir nova reivindicação se contador >= limite. Preservar registros históricos e tokens ativos; não bloquear finalização de tentativa já iniciada por redução posterior do limite.
- Distinguir falha recuperável anterior à chamada externa, esgotamento, inelegibilidade definitiva e efeito indeterminado. Não reclassificar indeterminada como falha comum. Reconciliação continua disponível independentemente do contador.
- Expor esgotamento à Central de Operações sem zerar contador. Nova tentativa manual requer contrato explícito de autorização/auditoria; não introduzir bypass nesta fase.
- Avaliar criação de grupo e notificações separadamente: contadores e semântica de reserva/envio não são idênticos. Não declarar cobertura por analogia.
- Antes da migration definitiva: validar seleção do bot e alterações concorrentes de configuração, ausência/configuração inválida, fronteiras 1 e 10, positivos e negativos em lote, chamadas como papéis operacionais e escopo de integração; preservar transições de lease e compensação. Definir comportamento de operação esgotada que mantém pendente outra operação incompatível.
- O ensaio atual usa injeção dinâmica em quatro definições e executa sob administrador do laboratório; não comprova identidade efetiva do worker, segurança do helper sob outros proprietários, persistência da proteção após COMMIT, recuperação do pacote ou cobertura de criação/notificações.
- Migration futura deve conter definições estáticas versionadas, guard e reversão específicas, entrar na sequência candidata e ser ensaiada com COMMIT e verificação independente. Não aplicar no Supabase remoto.

## Portões
Bloco 05 permanece aberto: limite definitivo, encaminhamento administrativo, reconciliação complementar, regressão final e evidências.
Bloco 07 preparação parcial: preflight TLS direto, Appsmith publicado e consumidores externos, recuperação específica e autorização explícita. Implantação NO-GO.
