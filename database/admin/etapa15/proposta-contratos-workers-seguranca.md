# Etapa 15 — Contratos operacionais e segurança (proposta de revisão, 01/12/2026)

Base examinada: f6a971bd52b7e1001b81311db7e2f991833bd6d4. Consultas remotas somente leitura. Não é migration executável nem autorização de implantação.

## P0 — Contratos ausentes
| RPC | Migration de origem | Assinatura (tipos) | Retorno |
|---|---|---|---|
| validar_renovacao_antes_mutacao_whatsapp | 20261126123000 | uuid,uuid,uuid | jsonb: autorizada, valida_ate quando autorizada |
| validar_primeira_concessao_antes_mutacao_whatsapp | 20261126124000 | uuid,uuid,uuid,text | jsonb: autorizada, motivo quando recusada |
| proxima_compensacao_whatsapp | 20261126125000; substituída em 20261127061312 | sem argumentos | uuid ou null |
| preparar_correlacao_criacao_whatsapp | 20261126126000 | uuid,uuid,uuid,text,text,text,text | preparado ou colisao |
| transicionar_mutacao_whatsapp | 20261126125000 | uuid,uuid,uuid,text,text | boolean |

Quatro contratos conferidos nos pontos de chamada em workerInclusaoGrupos.js e correlacaoCriacaoGrupo.js. O quinto está em mutacaoWhatsApp.js. A consulta to_regprocedure confirmou que este quinto também está ausente. Também estão ausentes primeira_concessao_operacional, calcular_renovacao_whatsapp, bloquear_renovacao_whatsapp, pn_cadastrado_elegivel, inclusao_elegivel_para_mutacao e fuso_renovacao_grupo_whatsapp nas assinaturas consultadas. A lista não é exaustiva; chamadas dinâmicas, funções de integração e assinaturas completas devem ser verificadas.

## Sequência de revisão (não executar diretamente)
1. Restaurar catálogo oficial em PostgreSQL descartável e repetir a sequência candidata de quatro migrations já homologadas: 20261120120000, 20261120121000, 20261126120000, 20261126121000.
2. Avaliar em conjunto 20261126122000/123000, revisando as redefinições de renovação e a necessidade de encadeamento; não presumir que a omissão anterior seja segura para os novos contratos.
3. Avaliar 20261126124000 (elegibilidade e normalização PN), 20261126125000 (fases, compensação, reconciliação), 20261126126000 (correlação, participantes, investigação), 20261126127000 (proteção JID), 20261126128000 (reinserção e atualização de helpers). Conferir dependências, campos, constraints, ACLs e alterações substituídas. Evitar reaplicar variantes históricas no alvo.
4. Tratar 20261126129000 e posteriores como frente separada de integração isolada; não liberar INTEGRACAO. Revisar o wrapper posterior de compensação antes de escolher a definição final.
5. Gerar novo delta incremental após homologar a sequência, com versões novas pelo mecanismo oficial. Provar lease/token incorretos e expirados, autorização negativa, idempotência, pagamento cancelado/renovação expirada, colisão de referência, compensação concorrente, evidência da mutação e ausência de efeitos externos. Verificar contratos positivos e negativos em ambiente descartável. Comparar esquema e ACLs antes/depois. Não liberar produção com qualquer contrato ausente.

## Propostas de privilégios (somente laboratório)
- Nove funções privadas com EXECUTE efetivo para anon via PUBLIC, porém sem USAGE do schema. Revogar PUBLIC e anon por assinatura, preservando antes o EXECUTE de authenticated quando necessário aos wrappers invoker e de service_role quando comprovadamente necessário. Testar chamadas indiretas e negativas; helpers de trigger não precisam de EXECUTE dos clientes para disparar triggers existentes.
- Candidatos a revogação de TRUNCATE de service_role: public.alunos, public.grupos_whatsapp, public.participacoes_grupo, public.periodos_acesso, public.turmas_grupos_whatsapp, public.operacoes_criacao_grupo_whatsapp. SQL de proposta: REVOKE TRUNCATE ON public.alunos, public.grupos_whatsapp, public.participacoes_grupo, public.periodos_acesso, public.turmas_grupos_whatsapp, public.operacoes_criacao_grupo_whatsapp FROM service_role; conferir privilégio efetivo depois e revisar herança. Não revogar SELECT/INSERT/UPDATE/DELETE indiscriminadamente; inventariar todos os consumidores, incluindo scripts administrativos e Appsmith. Operacoes_grupo_whatsapp já não concedia TRUNCATE.
- Não usar service_role no frontend. Não aplicar SQL remoto nesta etapa.

## CI candidata
Adicionar workflow de revisão em ubuntu-latest, permissions contents: read, timeout 25 min, acionamento manual e PR conforme política da branch; checkout, Node 22 (mesma versão existente), npm ci --ignore-scripts, docker pull postgres:17, node database/tests/run_catalogo_crm_etapa14.mjs. O runner cria PostgreSQL descartável com porta loopback e limpa ao finalizar. Confirmar requisitos, duração e comportamento de dependências antes de promover a CI; não fornecer secrets do Supabase ou WhatsApp. Esta proposta não foi executada nem instalada como workflow.

## Appsmith
Inventário de consultas reais ainda não confirmado. Usar branch codex/migracao-master-rpc e exportação versionada para mapear datasource, ação, página, argumentos, perfil e substituto RPC. Não remover JDBC antes de comprovar paridade, logout, expiração e negativas de acesso.

## Aceite
Não homologado: delta de cinco RPCs, dependências e testes dinâmicos, inventário completo de consumidores e Appsmith, CI hospedada. Preservar main, remoto, histórico e WhatsApp; INTEGRACAO bloqueada.
