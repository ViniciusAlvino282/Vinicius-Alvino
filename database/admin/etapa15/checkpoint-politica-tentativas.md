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

## Checkpoint 2338761 — variante estática de 12 etapas
CI 46795330409: quatro workflows, 13 modos PostgreSQL e consolidação aprovados. Job reversão 143167918316, artefato 15564315465. Aplicação/reversão específica após COMMIT, rollback de ambos, guard, rollback integral, preservação das operações e equivalência com pacote original após reversão aprovados. A variante é opcional, bloqueada e fora das migrations automáticas; o ensaio estrutural não comprova comportamento das RPCs estáticas sob identidade real do worker. Referência homologada substitui 07baad9 para este escopo.

### Auditoria complementar dos consumidores
- workerGrupos.js, workerInclusaoGrupos.js, workerCriacaoGrupos.js e worker.js usam UUID aleatório por processo como worker_id; não identificada associação explícita a bot_id nas chamadas inspecionadas. Não interpretar worker_id como bot_id. workersIntegracao.js usa wrappers específicos, cuja autorização por execução precisa ser preservada.
- Catálogo remoto exportado: reivindicar_notificacoes já possui teto literal n.tentativas < 5, independente do limite configurado; lease expirado antes do envio permite falha/reagendamento, depois do início resulta em resultado_indeterminado. Não substituir teto por 3 sem homologar contratos, reenvio administrativo e contagem histórica.
- Reserva de criação exige revisão separada do ciclo de falha segura, contador e identificação da operação: não aplicar automaticamente predicado das operações de participação.
- Bloco A concluído no laboratório; B aberto, C parcial. Manter variante desabilitada por padrão até validação funcional, identidade e decisão sobre esgotamento. Nenhuma mutação remota autorizada.
