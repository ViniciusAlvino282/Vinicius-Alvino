# Central de configurações — Supabase / GitHub

## Histórico do banco
As duas migrations neste commit são cópias fiéis da coluna `statements` de `supabase_migrations.schema_migrations` no Supabase atual. Datas: 20261127023329 (seis tabelas, auditoria) e 20261127024724 (schema privado, perfis, 12 RPCs).

**Portabilidade:** a segunda migration vincula as contas confirmadas do ambiente atual pelo e-mail e exige sua existência em `auth.users`. Para instalar em outro ambiente será necessário preparar os usuários ou refatorar o bootstrap numa migração separada, sem reescrever a migration já aplicada. Nunca reaplique ambas no banco atual.

## Segurança
A interface utiliza `public.crm_*` com JWT de usuário Supabase Auth, sem chave `service_role` no navegador/Appsmith. `magika_private.usuarios_perfis` é a fonte da autorização, verificada por RPC. Somente um administrador ativo; operador tem acesso de consulta. Estas RPCs não liberam execuções de workers nem produção WhatsApp.

## Regressão
Executar `database/tests/central_configuracoes_seguranca.sql` com `psql` (`ON_ERROR_STOP`), como proprietário autorizado do banco que contenha os perfis iniciais. Testes com `BEGIN/ROLLBACK`: 12 RPCs, admin/operador, usuário sem perfil, desativado, grants, auditoria, exclusividade administrativa e um bot operacional. Executado com identidades simuladas: **a autenticação real com Supabase Auth e Appsmith ainda está pendente**. O Security Advisor apontou proteção contra senhas vazadas desabilitada; RLS sem policies nas novas tabelas é bloqueio deliberado.
