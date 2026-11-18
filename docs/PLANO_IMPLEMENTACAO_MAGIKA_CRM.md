# Magika CRM — Plano de implementação

## Objetivo

Construir a aplicação administrativa Magika CRM sobre a base existente, preservando a separação entre interface Appsmith, dados e regras de negócio no Supabase e workers Node.js para integrações externas.

Este documento é o plano de execução inicial. Não substitui migrations, contratos de RPC nem decisões de produto já aprovadas.

## Decisões de produto já estabelecidas

- Venda/pagamento, matrícula, período de acesso e participação em grupo são conceitos e processos distintos.
- Um curso pode possuir várias turmas; cada turma representa uma oferta/horário distinto.
- Cada turma possui no máximo um grupo WhatsApp ativo.
- Renovações devem estender/conceder períodos de acesso sem apagar o histórico.
- Inclusões e remoções no WhatsApp exigem reivindicação controlada, confirmação posterior e reconciliação.
- O Mercado Pago será o destino da centralização gradual de pagamentos, mantendo Hotmart durante a transição.
- Supabase Free é o ambiente de desenvolvimento inicial; limites e evolução de plano devem ser reavaliados antes de produção.
- A interface segue Clean & Comfort Admin, com tema claro padrão, tema escuro opcional e preferência individual persistida quando a autenticação estiver pronta.

## Arquitetura alvo

| Camada | Responsabilidade | Repositório/serviço |
|---|---|---|
| Interface administrativa | Dashboard, navegação, formulários, listas, filtros e ações | Appsmith Cloud; repositório plataforma-crm-appsmith |
| Persistência e regras transacionais | Modelo relacional, RLS, views, RPCs e Triggers | Supabase PostgreSQL |
| Integrações e workers | Mercado Pago/Hotmart, notificações e operações WhatsApp | Node.js; repositório Vinicius-Alvino |
| Controle de versão | Alterações revisáveis, branches e histórico | GitHub |

O front-end não deve receber service-role/secret key. Ações privilegiadas devem passar por RPCs com autorização adequada ou backend. O uso de credenciais privilegiadas em uma datasource Appsmith precisa ser avaliado considerando quem pode executar consultas e quais usuários terão acesso à aplicação.

## Inventário técnico observado em 2026-11-17

### Supabase

Projeto ativo: `zdxrznerbxxdxdhlhmle`.

Tabelas públicas observadas:
- alunos
- cursos
- turmas
- produtos
- matriculas
- pagamentos
- periodos_acesso
- grupos_whatsapp
- turmas_grupos_whatsapp
- participacoes_grupo
- operacoes_grupo_whatsapp
- notificacoes

Views operacionais observadas:
- vw_pagamentos_pendentes
- vw_matriculas_solicitadas
- vw_acessos_proximos_vencimento
- vw_acessos_vencidos
- vw_remocoes_pendentes
- vw_resumo_operacional
- vw_notificacoes_pendentes

RPCs relevantes observadas incluem:
- registrar_compra_curso
- registrar_renovacao_acesso
- processar_acessos_vencidos
- reivindicar_operacoes_grupo_whatsapp
- reivindicar_inclusao_especifica_grupo_whatsapp
- reivindicar_remocoes_grupo_whatsapp
- reivindicar_remocao_especifica_grupo_whatsapp
- confirmar_inclusao_grupo_whatsapp
- confirmar_remocao_grupo_whatsapp
- reconciliar_inclusao_grupo_whatsapp
- reconciliar_remocao_grupo_whatsapp
- solicitar_reinsercao_grupo_whatsapp

Existe Trigger `trg_ativar_matricula_apos_pagamento` sobre INSERT e UPDATE de pagamentos, chamando `ativar_matricula_apos_pagamento()`.

Há 27 migrations registradas no momento do inventário. Não criar estruturas duplicadas antes de revisar os contratos existentes.

### Segurança — bloqueio para revisão antes de produção

O advisor de segurança reportou RLS habilitado, porém sem políticas, nas 12 tabelas públicas. Isso bloqueia o acesso de clientes com papéis anon/authenticated, mas não comprova que a aplicação esteja segura: uma conexão Appsmith com credencial privilegiada pode contornar RLS. Antes de liberar o CRM a múltiplos usuários, definir o modelo de autenticação, perfis/permissões e políticas por tabela. Revisar também funções SECURITY DEFINER e views para garantir que não ampliem acesso indevido.

Não desabilitar RLS e não criar políticas genéricas apenas para eliminar o aviso.

### Performance

O advisor apontou 12 chaves estrangeiras sem índices de cobertura. Avaliar índices conforme consultas reais e planos de execução, sem criar índices indiscriminadamente. Os avisos de índices ainda não utilizados devem ser reavaliados após carga operacional; não remover índices nesta etapa.

### Workers Node.js

O repositório existente contém workers de notificações e de inclusão/remoção de participantes via Baileys. Os workers específicos de grupos usam modo SIMULACAO por padrão e exigem confirmações explícitas para produção. A confirmação definitiva de operações depende de consulta posterior ao grupo. Preservar esses bloqueios e não executar operações reais durante desenvolvimento/homologação.

### Appsmith

O repositório dedicado `plataforma-crm-appsmith` já recebeu o bootstrap do Git Sync. O export observado contém a página inicial Page1 e consultas/JS Objects de teste gerados pelo Appsmith. Não editar manualmente os arquivos de exportação sem validar o formato e sem manter o Git Sync consistente. O conteúdo do datasource não deve ser copiado para documentação.

## Escopo funcional

### 1. Dashboard
- Indicadores de alunos, matrículas, pagamentos e acessos.
- Acessos a vencer e vencidos.
- Operações WhatsApp pendentes, falhas e indeterminadas.
- Notificações pendentes.
- Filtros por período, curso e turma.
- Indicadores derivados de views/RPCs já existentes, sem duplicar regras no front-end.

### 2. Alunos
- Pesquisa por nome, e-mail e telefone.
- Cadastro e edição.
- Detecção/alerta de possíveis duplicidades.
- Detalhe do aluno com cursos, turmas, matrículas, pagamentos, períodos de acesso, participação em grupos e histórico.
- Observações e trilha de alterações.

### 3. Cursos, produtos e turmas
- Cadastro e manutenção de cursos.
- Ofertas/produtos, preços e duração contratada.
- Turmas, datas, horários e fuso horário.
- Relacionamento da turma com seu grupo WhatsApp.
- Validações de consistência entre curso, produto e turma.

### 4. Vendas e pagamentos
- Registro e consulta de pedidos.
- Identificação do provedor e referência externa idempotente.
- Situações de pagamento, estorno e reembolso.
- Integração gradual com Mercado Pago e coexistência temporária com Hotmart.
- Conciliação e tratamento de eventos repetidos ou fora de ordem.

### 5. Matrículas e períodos de acesso
- Criação e acompanhamento de matrículas.
- Concessão, renovação, suspensão e encerramento.
- Histórico de períodos preservado.
- Regras de elegibilidade para inclusão/remoção em grupos.
- Tratamento de pagamentos que não devem gerar matrícula automaticamente.

### 6. WhatsApp e operações
- Cadastro/autorização de grupos.
- Criação de grupo por worker executor, inicialmente com mocks.
- Inclusão, remoção, reinserção e reconciliação.
- Histórico auditável, leases, idempotência e confirmação posterior.
- Ações manuais controladas e protegidas por permissão.
- Número dedicado para homologação/produção; não usar conta pessoal em testes de risco.

### 7. Notificações
- Geração de notificações por eventos e vencimentos.
- Fila, agendamento, tentativas, falhas e status indeterminado.
- Histórico de envio e controle de duplicidade.

### 8. Administração
- Usuários, papéis e permissões.
- Preferências individuais e tema claro/escuro.
- Configuração de integrações.
- Logs e auditoria.

## Plano de execução por fases

### Fase 0 — Auditoria e preparação
1. Revisar migrations, tabelas, constraints, índices, RLS, policies, views, Triggers e RPCs.
2. Revisar workers e contratos atuais de reivindicação, confirmação e reconciliação.
3. Conferir consultas e datasource Appsmith sem expor segredos.
4. Definir modelo de autenticação e autorização.
5. Preparar ambiente de homologação e mocks.

### Fase 1 — Fundação da interface
1. Padronizar navegação e layout compartilhado.
2. Implementar tokens de tema claro/escuro.
3. Criar Dashboard com consultas somente leitura.
4. Criar estados de carregamento, vazio, erro e sucesso.
5. Validar responsividade e acessibilidade.

### Fase 2 — Cadastro e operação acadêmica
1. Alunos e detalhe do aluno.
2. Cursos e produtos.
3. Turmas e grupos vinculados.
4. Matrículas e períodos de acesso.

### Fase 3 — Financeiro
1. Vendas e pagamentos.
2. Conciliação.
3. Mercado Pago em homologação.
4. Fluxo de coexistência Hotmart/Mercado Pago.

### Fase 4 — Operação WhatsApp
1. Painel de grupos e autorização.
2. Criação de grupo com mock.
3. Inclusão/remoção com mock.
4. Reconciliação e tratamento de indeterminados.
5. Homologação real com número dedicado e aprovação explícita.

### Fase 5 — Segurança, qualidade e produção
1. Políticas RLS por perfil e tabela.
2. Revisão de SECURITY DEFINER, views e permissões RPC.
3. Testes unitários, integração e ponta a ponta.
4. Observabilidade, logs e alertas.
5. Backup, recuperação e avaliação de limites/plano Supabase.
6. Checklist de implantação e operação.

## Critérios gerais de aceite

- Nenhuma credencial privilegiada no navegador ou em arquivos versionados.
- Nenhuma operação externa real executada por padrão em ambiente de desenvolvimento.
- Toda ação financeira e de grupo é idempotente ou possui proteção explícita contra duplicidade.
- O front-end não replica regras transacionais que pertencem ao banco/backend.
- Cada módulo apresenta carregamento, erro, vazio e confirmação de ações.
- O acesso a dados é validado por perfil, com RLS e permissões testadas.
- Migrations são revisadas, versionadas e testadas antes de produção.
- Os dados fictícios de teste são identificados e não confundidos com dados reais.

## Próxima entrega

Concluir a auditoria detalhada do contrato de dados e segurança, e então implementar o primeiro módulo vertical: Dashboard + consulta de alunos, usando apenas operações de leitura inicialmente. Em seguida, evoluir para cadastro/edição com autorização e validação.
