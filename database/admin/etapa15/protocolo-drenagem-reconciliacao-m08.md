# Drenagem, reconciliação e identidade — complemento M08
Estado: preparação suplementar, NO-GO. Não executar operações externas, suspensões ou DDL sem autorização.
## Coletor
coletar-drenagem-suplementar.mjs usa cliente pg dedicado previamente conectado pelo executor autorizado; BEGIN REPEATABLE READ READ ONLY, verificação de isolamento e read-only, quatro agregações e rollback. Não verifica TLS/identidade por si só: reutilizar os controles do preflight direto. Trata todos os pendentes/falhas como sem triagem; informa cron ativo e ações desconhecidas. Mantém suspensão de produtores, consumidores e cron como falsa até existir mecanismo separado de evidência verificada. Não permite aceitar drenagem automaticamente. Ausência de lease não prova ausência de efeito. SQL projetado para catálogo legado observado; validar em PostgreSQL descartável antes de integrar ao candidato 55 etapas. Dez testes com cliente simulado não comprovam execução SQL real.
## Reconciliação
1. Janela autorizada e inventário da identidade/sessão/consumidores. Suspender entradas e novas reivindicações, drenar chamadas em trânsito e registrar evidências.
2. Para cada indeterminada, identificar operação, tentativa, titularidade, correlação e evidência original em canal restrito; verificar estado atual e vigência. Não inferir efeito pelo contador, resultado local ou ausência de marcador.
3. Consultar exclusivamente o grupo e participante envolvidos com identidade autorizada; confrontar observação independente e journal. Ausência atual não demonstra ausência histórica.
4. Sem titularidade, marcador confiável ou correlação conclusiva, preservar em quarentena. Não criar identidade retrospectiva, repetir operação, fabricar evidência ou conceder acesso. Decisão administrativa específica com auditoria e autorização. Caso de efeito comprovado mas contrato legado incompatível: recuperar por procedimento específico homologado.
5. Três inclusões e uma remoção indeterminadas na coleta anterior: sem início externo/referência externa, sem acesso vigente/participação ativa; nenhuma reexecução automática. Nove notificações atrasadas: revisar pertinência, inclusive uma de próximo vencimento cujo período acabou e quatro remoções sem período diretamente associado. Preservar histórico; não enviar, cancelar ou alterar durante esta preparação.
6. Recoletar snapshot após tratamento autorizado, comprovar suspensão de cada consumidor e revisar antes de qualquer retomada.
## Matriz proposta de privilégios
- Appsmith administrador/operador: chave pública + JWT pessoal; somente RPCs autorizadas por perfil/sessão; nenhuma escrita direta ou acesso à identidade técnica.
- Criação: executar_rpc_worker_operacional com finalidade criacao e consultar_recuperacao_criacao_worker, vínculo de usuário/worker, escopo, titularidade e lease; sem mutações de participação/notificação fora do contrato.
- Inclusão: executar_rpc_worker_operacional com finalidade inclusao, validação de concessão/renovação, confirmação e compensação; sem criação/remoção arbitrária.
- Remoção: executar_rpc_worker_operacional finalidade remocao, confirmação e reconciliação restritas à operação; sem inclusão arbitrária.
- Notificação: contratos dedicados de reivindicação, reserva, início, retorno e confirmação/journal; verificar ACL e nome exato no candidato final, não conceder as rotinas legadas diretamente.
- Comercial: identidade específica para compra/renovação, ainda dependente do consumidor efetivo; não expor rotinas técnicas ao CRM.
- Cron: executor de geração de notificações com privilégios mínimos; suspender/retomar em janela.
- Custódia journal: papel específico sem login, chaves fora das projeções do CRM; provisionamento separado.
A matriz é proposta de escopo, não inventário ACL completo do candidato local. O wrapper operacional publicado usa allowlist de RPCs e verifica finalidade/titularidade; retornos tardios e recuperação seguem contratos próprios, não devem ser bloqueados indiscriminadamente por revogação. Não remover globalmente service_role.
## Caminhos públicos
Consulta estática do catálogo remoto: 33 funções públicas referenciam magika_private, 32 com EXECUTE authenticated, zero anon; uma função técnica gerar_notificacoes_automaticas. Apenas crm_consultar_minhas_sessoes contém marcador textual auth.sessions/session_id. Não prova ausência de validação transitiva. Testar no candidato cada caminho público com JWT residual, sessão revogada/expirada e perfil alterado. Não chamar funções mutantes remotamente.
## Portões
CI isolada aprovada 57/57 em 47201848495 (568e911). Novo coletor e dez testes simulados adicionados; confirmar CI 67 testes. Revalidar SQL em laboratório, vincular evidência à identidade/commit/instante e comprovar suspensão externa e triagem por fonte auditável. Integrar avaliador apenas após revisão de escopo. Referência canônica, candidato 55 etapas, recuperação do destino, Appsmith publicado e WhatsApp real continuam pendentes.
