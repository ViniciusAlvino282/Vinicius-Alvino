# Pacote operacional dos marcos de notificações M08

**Implantação NO-GO.** O pacote acrescenta a operação de MAR-49–51 ao gerenciamento e à simulação homologados. A migration instala o modo `legado`. A troca de produtor exige uma ação administrativa explícita.

## Aplicação e dependências

1. Confirmar a versão do catálogo, o proprietário do gerador, o cron existente, a identidade do worker de notificações e o conjunto efetivamente instalado de migrations de segurança. Reproduzir essas dependências num banco descartável. O pacote usa as migrations anteriores, a fila `public.notificacoes`, a renderização de modelos e as RPCs atuais do worker.
2. Aplicar na ordem `20261205080000_marcos_notificacao_gerenciamento.sql`, `20261205090000_marcos_notificacao_programacao.sql` e `20261205100000_marcos_notificacao_operacao.sql`. Aplicar apenas versões ausentes. A terceira migration instala a trilha privada e a RPC de consulta operacional, preserva as assinaturas das RPCs do worker e verifica a forma do gerador existente antes de substituí-la.
3. Executar os modos `--ensaiar-marcos-notificacao-m08` e `--integracao-marcos-auth` do catálogo PostgreSQL. O segundo modo autentica o worker dedicado via GoTrue/PostgREST e substitui o transporte WhatsApp por um simulador de loopback que bloqueia o carregamento da biblioteca de transporte real.
4. Após autorização de implantação, disponibilizar a versão do Appsmith que inclui a consulta **Operação registrada**. Conferir disponibilidade das RPCs e os dois perfis antes de autorizar a troca de produtor.

## Identidade, conflitos e tempo

- A chave `marco_notificacao:<aluno_id>:<grupo_id>:<dia_civil>` identifica a oportunidade no fuso `America/Sao_Paulo`. A chave primária composta identifica o mesmo escopo na trilha privada. A cobertura é a união de períodos confirmados deste aluno e grupo. O dia de início é excluído, então um novo episódio iniciado após uma interrupção no mesmo dia não abre segunda oportunidade. O período final e a decisão do marco são atributos versionados. Leases e contadores de tentativa continuam na fila.
- Por padrão, o início autorizado é 08h. A tentativa precisa ocorrer no dia civil programado, a partir do horário individual ou padrão e antes do limite. A janela terminada às 20h exclui o instante 20:00. Sem janela, o limite é a próxima meia-noite civil. Um marco configurado exatamente no fechamento tem a oportunidade encerrada. O gerador registra a previsão conhecida para o dia seguinte, sem enfileirar avisos futuros. Se ficar indisponível o dia inteiro, encerra essa previsão ao retornar. Uma programação que o gerador nunca chegou a observar não entra no histórico por reconstrução retroativa.
- Mensagens e horários equivalentes são consolidados. O menor UUID identifica de forma estável o marco selecionado nesse caso. Alternativas diferentes ficam em conflito, com os candidatos e as revisões registrados. Para liberar um caso assim, o responsável deve alinhar a configuração ou aprovar um critério comercial. A consulta do CRM é agregada e mantém as mensagens e os identificadores de aluno e fila privados.

## Corte controlado e reversão

1. Obter autorização específica. Em modo legado, pausar ou drenar operacionalmente as reservas de proximidade em andamento. Conferir separadamente os estados pendente, falha, processamento, enviada e indeterminada. Exportar contagens por estado e dia e preservar a trilha para validação do corte.
2. Como proprietário das migrations, executar `SELECT magika_private.marcos_mudar_modo('marcos');` somente depois da autorização. A mudança é transacional, serializa com o gerador e recusa o corte se encontrar avisos legados em processamento. A operação cancela com motivo apenas pendências/falhas legadas sem início. Um aviso legado enviado no mesmo dia bloqueia o escopo naquele dia. Um resultado legado indeterminado bloqueia novas oportunidades daquele aluno e grupo até a reconciliação. Confirmar esses bloqueios no primeiro ciclo observado.
3. Conferir uma única geração de proximidade, o horário de abertura e o de fechamento, e um envio cujo início ocorreu dentro da janela com confirmação posterior. Avisos manuais, de vencimento, de remoção e de renovação continuam no fluxo existente.
4. Para reverter a operação, executar `reverter-operacao-marcos-m08.sql`. A pausa bloqueia novos inícios e materializações, mantém leases iniciados e permite confirmar ou investigar resultados. Conserva fila, motivos e trilha. Voltar automaticamente ao produtor legado poderia duplicar avisos já processados. Reaplicar a migration preserva o modo atual. As reversões estruturais de gerenciamento e programação permanecem restritas aos cenários sem uso indicados nos respectivos scripts.

## Roteiro funcional no Appsmith publicado

Depois de autorização explícita de publicação, validar com administrador e operador que **Simular programação** mostra projeção e **Operação registrada** mostra ocorrências persistidas. Conferir modo, marco selecionado, candidatos, horário, pendência, envio, indeterminação e encerramento. Confirmar que indisponibilidade da RPC ou sessão revogada aparece como erro e que nenhum detalhe privado é exibido. Registrar perfis, horário em São Paulo, SHAs, CI e evidência visual. Até essas verificações e a autorização de ativação, manter NO-GO.
