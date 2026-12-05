# Marcos de notificações M08

Estado **NO-GO**. Este pacote habilita a configuração e a simulação consolidada dos marcos. A fila, o gerador legado, o cron e os consumidores continuam com os contratos anteriores. A simulação é uma leitura e a contagem é de acessos por marco, inclusive candidatos em conflito.

## Ordem e verificação

1. Em laboratório descartável, restaurar o catálogo CRM e comparar o esquema com o catálogo versionado de 01/12. A migration `20261205080000_marcos_notificacao_gerenciamento.sql` depende de `auth.uid()` e dos perfis CRM.
2. Aplicar `20261205090000_marcos_notificacao_programacao.sql` sobre o gerenciamento. Ela adiciona horários, isolamento dos objetos privados, validação de janela e a projeção consolidada. Nenhum novo cron nem consumidor deve ser iniciado por este pacote.
3. Executar `node database/tests/run_catalogo_crm_etapa14.mjs --ensaiar-marcos-notificacao-m08`. O runner valida ambas as migrations, ACL, revisão concorrente, reversão antes de uso e bloqueio de reversão após configuração.
4. No Appsmith de laboratório, conferir as quatro RPCs de gerenciamento e as RPCs de consulta e gravação de horários, horário individual e simulação. A interface pode continuar com gerenciamento quando as novas RPCs estiverem indisponíveis.
5. Registrar o catálogo alvo, o produtor e todos os consumidores efetivos, inclusive o cron, antes de qualquer pacote de ativação futura. A aplicação no Supabase remoto, o Appsmith publicado e WhatsApp real precisam de autorização separada.

## Reversão de configuração e simulação

Aplicar `database/admin/etapa15/reverter-marcos-programacao-m08.sql` somente antes de uso dos novos horários. A reversão adquire locks e recusa prosseguir quando existe revisão global publicada no banco, horário individual ou histórico de alteração de horário. Preservar esses dados e manter o fluxo desligado quando houver uso. A reversão do gerenciamento inicial continua sujeita ao bloqueio próprio. A simulação nunca toca nas notificações legadas.

## Condições para o corte operacional

- Confirmar a política após atraso, fechamento de janela e indisponibilidade, inclusive autorização de retries nestes casos. A revisão MAR-49–51 permite reaproveitar comportamentos existentes comprovadamente compatíveis. O gerador legado agenda imediatamente e o ciclo de retry pode atravessar a janela. Aplicar essas regras aos marcos exigiria uma decisão de produto.
- Usar um único produtor de proximidade e preservar os fluxos independentes de vencido, remoção e mensagens manuais. Planejar o corte por estado e chave da fila, com pausas e drenagem autorizadas. Preservar enviadas, marcadores, leases, tentativas e resultados indeterminados. Reconciliar qualquer efeito incerto antes de novo envio.
- A chave proposta `marco_notificacao:<periodo_id>:<marco_id>:<dia>` permite duplicidade ao trocar o vencedor ou o período após renovação. O corte operacional deve identificar o acesso contínuo e o dia civil em São Paulo, preservando a identidade da ocorrência e separando a tentativa. Validar essa identidade contra o legado e os consumidores efetivos antes de gravar a primeira ocorrência.
- A projeção já segue a cadeia de renovações confirmadas e identifica conflitos. Ainda faltam a resolução persistida por dia/modalidade, a renderização definitiva na fila e a revalidação antes de cada efeito operacional. A janela de configuração por minuto admite os horários-limite de 08:00 e 20:00. Isso não decide o tratamento após ultrapassar 20:00.

## Roteiro de homologação funcional

Em ambiente descartável, administrador e operador consultam horários, conferem os padrões, salvam revisão e editam o horário individual. Simular datas em São Paulo com marcos inativos, renovação confirmada e duas regras concorrentes. Confirmar os estados de prévia e a ausência de acessos identificáveis. Conferir o erro para janela incompatível, revisão antiga, RPC ausente e sessão revogada. Somente o administrador consulta histórico administrativo e exclui logicamente o marco. Comparar o estado da fila antes e depois e registrar as evidências por SHA.
