# Checkpoint 02/12/2026 — consumidores e transição legada
Estado: NÃO AUTORIZADO PARA IMPLANTAÇÃO.
## Referência
CI 46998515211: REFERENCIA_OFFLINE_COMPATIVEL, 58 migrations, 36 candidatas, 43 etapas, SHA-256 dbb034e4ddaf55a98da92b0d5e32328e384adcb28cdd4699586d4c594b428626. Criação 46998515026 success. Referência 36a7097; workflow 87de258.
## Consumidores
Appsmith master 1485312e26bf902175fe77558884b8c3016f5118; candidato 84fdc380b21f75484dffc2f2474f43654ccaddd3. Publicação efetiva e login pós-SSL não confirmados. Snapshot pg_stat_activity: dois PostgREST ociosos, pgbouncer e serviços internos, sem cliente postgres externo observado. Edge Functions: zero. Cron job 1 ativo 0 11 * * *, postgres, MD5 4133e85cdeaa466c58fb98d71399f7ab. Não equivale à ausência de consumidores externos.
## Inventário agregado somente leitura
Participação: 18 registros (5 concluídos, 1 falha, 4 indeterminados: 3 inclusão e 1 remoção; 8 pendentes: 5 inclusão e 3 remoção). Os 12 não terminais não possuem lease nem marcador; 8 pendentes nunca tentados. Notificações: 9 pendentes, todas vencidas na agenda, zero tentativas, lease e marcador; 1 aviso próximo vencimento WhatsApp, 3 vencidos WhatsApp, 1 remoção interna, 4 remoções WhatsApp. Total de 21 registros requer triagem, não reprocessamento automático.
## Critérios para ensaio descartável
Preservar 27 registros, inclusive seis concluídos/falha de participação; não inventar confirmação, titularidade ou tentativa; manter indeterminados em quarentena até reconciliação conclusiva; revalidar elegibilidade dos pendentes, autorização do grupo e período; reavaliar notificações vencidas; distinguir canal interno de WhatsApp; demonstrar idempotência e preservação de histórico após COMMIT, reversão e recuperação. Fixtures devem ser sintéticas, sem PII, sem chamadas externas. O fixture existente de recuperação cobre estados gerais, mas não comprova esta matriz legada.
## Janela futura (não executar)
Confirmar versão e chave efetiva Appsmith sem revelar segredo; testar admin/operador; inventariar e suspender workers, tarefas administrativas, cron e entradas comerciais com confirmação de drenagem; registrar checkpoint de filas e backup restaurável; validar recuperação em clone; repetir preflight direto; autorizar explicitamente variante definitiva. Não restaurar cegamente após novas escritas. Nenhuma mutação remota autorizada.

## Resultado do ensaio de transição

A execução PostgreSQL 47004537324, no checkpoint d0ff4e4, passou da unicidade do bot e falhou porque a fixture de inclusão omitia as referências comerciais obrigatórias. A correção cria matrícula e pagamento sintéticos nas inclusões e usa o tipo de concessão exigido nas remoções. O ensaio não altera constraints, permissões ou migrations candidatas.

A composição descartável exercitou as RPCs das oito pendentes. Duas fixture elegíveis receberam lease e a reivindicação repetida não ganhou outro lease. Grupo sem autorização, grupo indisponível, pagamento pendente, reinserção com período vencido, remoção com vigência ativa e concessão concorrente foram recusados. As quatro indeterminadas sem titularidade não ganharam lease ou confirmação. As cinco concluídas e a falha histórica foram mantidas como controles. Reivindicações positivas do ensaio foram revertidas antes de qualquer marcador ou chamada externa.

Nas nove notificações, o perfil de inclusão recebeu recusa de autorização. A RPC do notificador selecionou quatro avisos WhatsApp de acesso e excluiu as cinco notificações de remoção pendente, sendo uma interna e quatro WhatsApp. Um dos quatro avisos seleccionados estava ligado a período vencido. O ensaio confirmou a recusa do início com lease incorreto ou expirado e reverteu a reivindicação. A triagem dos avisos, especialmente o tratamento de obsolescência, continua portão obrigatório para retomada real.

Os 27 registros da matriz foram comparados após COMMIT, copiados em backup integral e comparados no clone restaurado, mantendo a origem intacta. Aplicação sequencial e integral, falha intermediária e reversão das definições da criação com dados pós-COMMIT foram ensaiadas separadamente pelo runner do pacote. A ordem das 43 etapas, o hash do pacote e os bloqueios permanecem os mesmos.
