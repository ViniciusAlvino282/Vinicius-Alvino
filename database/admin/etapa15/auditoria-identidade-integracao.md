# Auditoria de identidade e contrato — integração
Base examinada bb01f72. Sem alteração remota.

## Contratos
contratos-integracao.json lista os argumentos enviados pelas 30 RPCs examinadas em workersIntegracao.js, notificacoesIntegracao.js e controleIntegracao.js, incluindo p_execucao_id. A inspeção manual das definições nas migrations de origem não identificou nomes de parâmetros incompatíveis; argumentos omitidos de reivindicação/finalização são opcionais nas definições examinadas. As assinaturas finais, ACLs e retornos precisam ser testados no catálogo reconstruído, não se presume compatibilidade dinâmica. O código de composição usa também processar_acessos_vencidos_integracao, fora do inventário original de três módulos.

## Identidade e papéis
20261126129000 define papéis NOLOGIN NOINHERIT NOSUPERUSER NOBYPASSRLS NOCREATEROLE NOCREATEDB e verifica memberships de saída. O authenticator pode SET ROLE sem herança quando existente. O executor é validado via auth.uid(), papel real, identidade habilitada, execução ativa e autorização vigente não revogada; locks compartilhados de identidade/execução/autorização serializam revogação. O administrador só controla execuções próprias. Não depende de user_metadata. O cliente limita a origem a loopback e recusa credenciais privilegiadas.

## Achado P0: JWT antigo em RPC do CRM
A migration cria política restritiva somente sobre tabelas diretamente acessíveis a authenticated. No catálogo oficial atual há RPCs públicas SECURITY DEFINER concedidas a authenticated, sem acesso direto às tabelas. Portanto a política restritiva sozinha não prova isolamento de uma identidade técnica com JWT anterior ao hook quando essa identidade também possuir perfil ativo no CRM. O teste histórico autorizacao_integracao_local.sql inclusive rejeita genericamente SECURITY DEFINER pública para authenticated e pressupõe acesso direto a turmas; deve ser adaptado, não simplesmente ignorado. Proposta: negar identidade cadastrada em integracao_privada.identidades no ponto comum de autorização CRM (incluindo identidade desabilitada), verificar todas as RPCs que não usam o ponto comum e impedir coexistência de perfis ativos no bootstrap. Testar JWT antigo e novo, operador e administrador, sem regressão. Não implementar automaticamente antes da sequência de integração estar homologada.

## Testes
Existem autorizacao_integracao_local.sql e run_autorizacao_integracao_concorrencia.mjs para isolamento, expiração, revogação e concorrência; a versão histórica não foi executada nesta rodada. O teste de composição é uma ponte de Auth, não GoTrue/PostgREST real. Não liberar INTEGRACAO. CI hospedada sem confirmação.
