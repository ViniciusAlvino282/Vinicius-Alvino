# Consolidação administrativa somente leitura — 03/12/2026
Referência técnica 2c0bdd40b2a342f3dc81540d08a6b0a08b910cf0. NO-GO. Nenhuma alteração no Supabase, Appsmith, WhatsApp ou main/master.
## Evidência
Cinco workflows aprovados: 47156210143 (14 modos PostgreSQL e consolidação), 47156209755, 47156210096, 47156209899, 47156209794. A validação local da limpeza rastreável ainda requer comprovação própria; volume residual preservado. Candidato laboratorial de 53 etapas; hash registrado no parecer interno. SQLSTATE 55000 pós-COMMIT é recusa preservativa, não reversão integral.
## Triagem preliminar
Consulta SELECT com vínculos comerciais e janelas temporais, 12 operações não terminais e 9 notificações. Numeração abaixo por ordem UUID dentro de cada fila, apenas ilustrativa do snapshot, não identificador persistente; repetir em janela congelada e registrar IDs em ambiente autorizado, fora do Git.
- O01, O09, O11: inclusão indeterminada (2, 1, 2 tentativas); O10: remoção indeterminada (1 tentativa). Sem lease, marcador ou referência externa: manter quarentena, não inferir ausência de efeito.
- O02/O07: remoção, grupo não autorizado e indisponível; O03/O04: primeira concessão, grupo não autorizado e indisponível, pagamento aprovado e matrícula ativa; O05: renovação, grupo não autorizado e indisponível, base vencida; O06: reinserção, grupo não autorizado e indisponível, janela vigente; O08: remoção, grupo não autorizado e indisponível, janela vigente (bloqueio adicional); O12: primeira concessão, grupo autorizado/disponível/ativo, matrícula ativa, pagamento aprovado, sem janela vigente; somente candidata à revalidação completa. Todas as oito pendentes sem tentativas, lease ou marcador.
- N02: próximo vencimento, período vencido; propor cancelamento auditável, preservar histórico. N03/N04/N09: acesso vencido, sem janela vigente, reavaliar pertinência e renovação. N06: remoção interna, período vencido, tratar em rotina própria. N01/N05/N07: remoção WhatsApp sem período, investigar vínculo; N08: idem com janela vigente, bloquear. Todas as nove atrasadas, sem tentativa, lease ou marcador.
- Seis terminais preservados; nenhuma decisão autoriza mutação, lease ou envio. Repetir consulta e comparar projeção na janela; avaliar status e regras completas, operações concorrentes, autorizações, vínculo e evidências externas. Janela temporal isolada não prova elegibilidade.
## Consumidores
Cron job 1 ativo, 0 11 * * * UTC (08h Recife). Snapshot: PostgREST, exporter, dois clientes ociosos sem identificação, scheduler. Não prova ausência de consumidores externos. Confirmar e drenar todos, inclusive produtores comerciais, workers e cron, na janela autorizada.
## Contratos
Appsmith master 1485312e26bf902175fe77558884b8c3016f5118 confirmado; publicação e chave efetiva não comprovadas. Novas RPCs de consulta usam SECURITY DEFINER, search_path vazio, autorização interna e EXECUTE authenticated; funções auxiliares privadas com revogações explícitas. Revisão estática parcial, não substitui matriz efetiva nem teste visual. Contrato de transporte já documentado; usar ensaio isolado com contas consentidas e conteúdo sintético, sem reenvio.
## Portões
1. Limpeza local rastreável e exceção do volume; possível credencial exposta exige tratamento autorizado.
2. Appsmith publicado, perfil admin/operador, chave efetiva sem exposição, navegador notebook/celular.
3. Ensaio WhatsApp isolado, correlação independente de aceitação/entrega/leitura.
4. Preflight direto TLS/identidade; Session Pooler somente coleta autorizada, não substitui preflight de destino.
5. Inventário completo, janela, suspensão/drenagem, triagem individual revisada com referência estável.
6. Variante de produção específica e homologada, identidades, backup do destino restaurado em clone, compensação pós-COMMIT revisada.
7. Autorização explícita de aplicação e retomada, verificação de contratos e retomada gradual.
Não repetir regressão funcional sem mudança pertinente. Não remover guard. Este documento não é autorização nem homologação externa.
