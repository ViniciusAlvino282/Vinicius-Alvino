# Contrato de transporte de notificações

O lockfile e o pacote instalado registram Baileys 6.7.24. Em `lib/Socket/messages-send.js`, a opção `messageId` substitui o identificador padrão, e `sendMessage` retorna a mensagem local após `relayMessage`. Em `lib/Socket/socket.js`, a escrita do frame usa o callback do WebSocket com timeout. Os recibos chegam separadamente em `lib/Socket/messages-recv.js`. Para destinatário direto, `messages.update` pode trazer status. Em grupos, `message-receipt.update` traz recibo por participante.

| Evidência | Origem e garantia local | Limite e transição permitida |
|---|---|---|
| Reserva de `messageId` | Transação PostgreSQL do marcador cria a referência e autoriza uma única chamada pela tentativa vencedora. | Ainda não há chamada externa. O worker só avança depois de preparar o journal e persistir a evidência. |
| Journal preparado | Arquivo HMAC e digest persistido na tentativa, vinculados a sessão, worker e referência. | A preparação pode anteceder uma queda em qualquer ponto. A evidência isolada mantém o resultado indeterminado. |
| Retorno local | `sendMessage` resolveu e devolveu o ID reservado. O journal correlacionado foi persistido. | A fila pode registrar `enviada` no fluxo ativo com lease e duas fases válidas. Esse status registra retorno local, sem afirmar aceitação, entrega ou leitura. |
| `SERVER_ACK` | Sinal que Baileys associa ao recibo `sender`. Deve ser correlacionado por direção, conversa e ID. | A semântica desse sinal para aceitação externa precisa de validação independente. O evento não muda a fila. |
| Entrega | `DELIVERY_ACK` direto ou `receiptTimestamp` de um participante do grupo. | O evento diz respeito ao destinatário correspondente. Falta de evento não prova falta de entrega. O evento não muda a fila. |
| Leitura | `READ` direto ou recibo com `readTimestamp` por participante. `read-self` e áudio reproduzido exigem distinguir origem e tipo no ensaio. | Ordem, duplicidade e cobertura podem variar. Um participante não representa o grupo. O evento não muda a fila. |
| Timeout, desconexão, ID divergente ou recibos conflitantes | Erro de transporte, retorno incompatível ou eventos que não sustentam a mesma tentativa. | Depois do marcador, preserve a quarentena. Reconexão e ausência de recibo não autorizam novo efeito. |

O adaptador descarta eventos de conexão do socket substituído. Eventos de status e recibos ficam fora da máquina de estados da fila. O callback `getMessage` não devolve conteúdo ao caminho de retransmissão da biblioteca quando ela recebe `retry`. O worker preserva a quarentena, inclusive depois de recuperar o journal.

## Matriz C21–C34 — complemento de recuperação

### Comunicado coletivo F07-B

- A fila distingue destinatários individuais e coletivos. A RPC administrativa enfileira somente modelos de comunicado previamente aprovados para uma turma com grupo autorizado. Avisos individuais e dados financeiros continuam restritos ao fluxo individual.
- A reserva registra o JID do vínculo persistido e o worker verifica a conta administradora no grupo antes do envio. A mesma tentativa, referência de transporte e trilha de journal sustentam a recuperação. O estado enviado indica aceite observado no transporte, sem confirmar entrega ou leitura.
- A validação prévia da homologação consulta o grupo existente. O envio real exige autorização interativa. Estado **NO-GO**.

### Participantes dos grupos WhatsApp

- A confirmação da criação vincula um único grupo à turma, confirma as presenças comprovadas e enfileira os demais elegíveis no mesmo grupo. A criação operacional usa até 20 alunos no IQ inicial por padrão. `WORKER_CRIACAO_MAX_PARTICIPANTES` ajusta somente esse lote.
- Inclusão e remoção aceitam IDs distintos, separados por vírgula, nas variáveis `WORKER_INCLUSAO_OPERACAO_ID` e `WORKER_GRUPOS_OPERACAO_ID` e os processam em lotes de até 20. Cada operação mantém seu lease, marcador e confirmação. Respostas parciais e ausências de resposta seguem o fluxo de reconciliação.
- O limite é de 1.024 membros com o bot. A RPC `crm_listar_impedimentos_capacidade_whatsapp` oferece ao administrador os impedimentos registrados. A migração incremental deve ser aplicada após a trilha congelada em ambiente descartável.
- A regressão local aprovou 14 modos PostgreSQL e 338 testes Node, com 2 ignorados e zero falhas. O ensaio SQL cobriu o lote inicial de 20, a inclusão remanescente e uma matrícula posterior na mesma turma. A simulação de 1.025 inclusões ocupou 1.023 vagas e registrou dois impedimentos com o bot no grupo.
- O próximo passo para exposição na interface é conectar a consulta administrativa à Central na cópia descartável. Estado **NO-GO**.

| Área | Evidência no candidato de 53 etapas | Limite |
|---|---|---|
| Reserva, correlação, recuperação e quarentena | C2 restaurou papéis, catálogo e dados em cluster independente. C3 recuperou o journal do efeito simulado com a mesma tentativa, sessão e referência. A retomada rejeitou o item incerto e reivindicou item elegível. | Backup anterior à reserva ou correlação indisponível exige manter consumidores suspensos e bloquear a substituição automática. |
| Consultas, evidências e investigação | C2 validou uso de duas vigências, permissões negativas e replay. C3 registrou ambas as fases, preservou a quarentena e registrou decisão inconclusiva. C4 preservou o histórico. | A prova de transporte externo segue pendente. |
| Limites e concorrência operacional | C4 verificou rollback transacional e bloqueio pós-COMMIT com dados, contratos e permissões preservados. C5 conferiu os hashes do candidato bloqueado. | Reversão destrutiva e implantação permanecem bloqueadas. |
| Rastreabilidade do laboratório | C2 confirmou limpeza do PostgreSQL e do backend sintético, incluindo volumes identificados, rede e dump. D verificou a seleção de evidência por job e tentativa em 11 testes locais e na CI PostgreSQL. O workflow Windows foi aprovado na segunda tentativa. [Parecer interno](parecer-tecnico-interno-20261203.md) | O volume histórico de 46 MB permanece preservado. |

## Ensaio externo controlado para uma janela futura

1. Separe duas contas de teste consentidas e um destinatário direto. Para o caso de grupo, use somente participantes de teste. Use uma sessão exclusiva, conteúdo sintético e um banco descartável, sem vínculo com o CRM publicado.
2. Registre a versão e o cenário antes de cada tentativa. Correlacione reserva, preparação, retorno local, eventos `messages.update`, `message-receipt.update` e `connection.update` pelo ID reservado, direção, destinatário e relógio. Use identificadores redigidos nas evidências. Exclua mensagem, telefone, credenciais, chaves, lease e conteúdo da sessão dos logs.
3. Observe separadamente a confirmação mostrada no emissor, o recebimento independente no destinatário e a leitura realizada pelo destinatário. Compare a observação independente com os eventos do Baileys e anote quando nenhum evento correspondente chegar.
4. Reproduza desconexão e recuperação da sessão em casos separados, com uma única solicitação por tentativa e sem reenvio. Compare eventos duplicados, atrasados e fora de ordem. Pare diante de destinatário ou ID divergente, efeito duplicado ou sinal inconclusivo.
5. Guarde as evidências fora do repositório e revise a matriz antes de propor transições. A ausência de evento mantém o caso indeterminado. A abertura de uma janela de teste não libera implantação, decisão conclusiva nem reenvio automático.

## F08 — Evidências da janela operacional

| Área da matriz C21–C34 | Evidência operacional | Resultado |
|---|---|---|
| Vínculo de turma, capacidade e participantes | F04 e F04-B comprovaram a criação e o vínculo em laboratório. F05-B e F06-B comprovaram as operações de participantes. | Aprovado na janela descartável. |
| Notificação e correlação | F07 aprovada. Na F07-C, o aceite do servidor foi persistido em 04/12/2026 às 05:51:54 UTC. O banco retornou `enviada`, `id_externo` correspondente à reserva, `aceite_transporte_em` preenchido e exatamente uma tentativa. O journal assinou as fases `preparada` e `retorno_local`, ambas correlacionadas com os registros do banco. | F07-C aprovada para aceite de transporte. Entrega e leitura seguem sem verificação. |
| Quarentena e recuperação | F07-B teve confirmação visual no WhatsApp e HTTP 404 na RPC de aceite. A tentativa permanece `resultado_indeterminado`, com journal de preparação e uma única tentativa. Após a atualização do cache, 149 RPCs foram reconhecidas. | Reenvio proibido. Ensaio simulado reproduziu HTTP 404 após ACK, comprovou o retorno gravado no journal e a ausência de reenvio na retomada. |
| Rastreabilidade e encerramento | Conferência SQL em transação somente leitura e verificação das assinaturas HMAC. O encerramento controlado removeu os recursos do laboratório ativo. A sessão de teste necessária foi verificada após a limpeza. | Evidências preservadas localmente. |

Os registros originais estão em `C:/Projetos/Magika-CRM/logs`, nas pastas F04-B, F06-B-F05-B-F07, F07-B e F07-C. As verificações desta rodada estão em `f08-verificacao-banco.json`, `f08-verificacao-journal.log` e no log de encerramento da pasta de controle F04-B.

## F09 — Parecer técnico e operacional

Homologação operacional aprovada no laboratório para os cenários comprovados. O aceite coletivo da F07-C é anterior à correção. A revisão `ebe0e23` grava o retorno correlacionado no journal antes de chamar a RPC de aceite. A revisão `bd82a17` remove a dependência de ANSI nas verificações de subprocessos. A primeira execução com ANSI forçado detectou sete falhas de teste, corrigidas na versão consolidada.

A regressão Node 26 em `042ae20` totalizou 345 testes, com 343 aprovados, zero falhas e dois condicionais ignorados. A contagem inclui três testes de consolidação que chegaram com a revisão remota `c7e65b7`. Evidência em `f08-node-consolidado.tap`. A validação offline confirmou ordem, hashes, determinismo e bloqueios das 55 etapas do candidato administrativo em `f08-manifesto-candidato.log`.

Os 16 modos PostgreSQL da CI passaram em Docker local descartável. As três rodadas cobriram a integração do backend com transporte simulado, os outros 13 modos da matriz inicial e os dois modos administrativos incorporados da branch remota. `f08-postgres-consolidado.json` relaciona cada modo ao resultado original. `f08-indice-evidencias.json` registra os caminhos e hashes das evidências locais.

Produção permanece **NO-GO**. A ocorrência de Bad MAC permanece registrada como ressalva. Próxima atividade concreta em janela autorizada é correlacionar sinais independentes de recebimento e leitura e investigar a sessão associada ao Bad MAC, sem reutilizar as notificações F07-B e F07-C.
