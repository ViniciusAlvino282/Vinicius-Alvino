# Etapa 15 — matriz candidata e checkpoint 01/12/2026

Referência homologada: b6805d366f96382d2faa9fee92beb2361e77371f.
CI PostgreSQL: https://github.com/ViniciusAlvino282/Vinicius-Alvino/actions/runs/46770259175 (11/11 e consolidação aprovados).
Escopo: catálogo reconstruído, fixtures sintéticas; não é autorização de implantação.

## Matriz candidata
| Papel | Objeto | Antes | Candidato |
|---|---|---|---|
| anon/authenticated | 30 tabelas | Sem acesso direto | Preservar |
| service_role | 18 tabelas públicas | DELETE/TRUNCATE | Revogar ambos |
| service_role | 19 tabelas | SELECT/INSERT | Preservar |
| service_role | 18 tabelas | UPDATE | Preservar |
| anon | 9 funções privadas | EXECUTE implícito | Revogar PUBLIC/anon |
| authenticated | auditar_preferencias_usuario() | EXECUTE implícito | Revogar |
| authenticated/service_role | demais funções privadas | privilégios anteriores | Preservar no ensaio, revisar necessidade individual |
| service_role | magika_private | sem USAGE | Preservar |
| executor dedicado | gerar_notificacoes_automaticas() | inexistente | proprietário NOLOGIN/NOBYPASSRLS, SECURITY DEFINER |

Tabelas DELETE/TRUNCATE: alunos, curso_aulas, curso_categorias, curso_materiais, curso_midias, curso_modulos, cursos, grupos_whatsapp, matriculas, notificacoes, operacoes_criacao_grupo_whatsapp, pagamentos, participacoes_grupo, periodos_acesso, produtos, turma_encontros, turmas, turmas_grupos_whatsapp.

Executor: SELECT por coluna em 11 tabelas; UPDATE(status) em periodos_acesso e participacoes_grupo; INSERT por coluna em notificacoes e operacoes_grupo_whatsapp. Políticas RLS direcionadas ao executor. Sem DELETE, TRUNCATE, CREATE nos dois schemas ou associação de anon/authenticated/service_role. Seis EXECUTE efetivos em public/magika_private: gerar_notificacoes_automaticas(), processar_acessos_vencidos(), antecedencia_notificacao_futura(text,integer), modelo_notificacao_bot_unico(text), renderizar_notificacao_futura(text,text,text,text,text,text,timestamptz), crm_validar_modelo_mensagem(text). Detalhes executáveis: database/tests/contratos_catalogo_crm_etapa14.mjs.

## Evidências e limites
34 arquivos backend, 91 funções do catálogo e 46 metadados REST Appsmith (81a9277) inspecionados sem DELETE direto no banco identificado. Não exclui SQL dinâmico, rotinas administrativas, migrations candidatas ou consumidores externos. Appsmith: 46 POST, 43 referências Authorization; sem literal service_role ou prefixo sb_secret_ encontrado. Não comprova classificação da chave ou versão publicada.
Nove funções privadas e duas sobrecargas de cursos aprovadas nos cenários implementados. Workers candidatos com ACL reduzida aprovados; composição de integração é modo separado, não comprova todas as mudanças simultaneamente.

## Gate de implantação
P0: validar versão publicada, classificação das credenciais sem expor valores, consumidores externos e rotinas agendadas/administrativas. Verificar catálogo remoto e memberships, ACLs efetivas e drift imediatamente antes de qualquer mudança.
P1: extrair DDL candidato para arquivos de aplicação/reversão separados, capturar ACLs originais (inclusive NULL/default e grantor), proprietário, configuração e políticas; testar aplicação e restauração exata em laboratório. Reversão deve restaurar proprietário postgres e SECURITY INVOKER originais, remover políticas/grants dedicados e papel somente após verificar dependências, restaurar ACLs originais sem ampliar direitos. Não executar DROP OWNED genérico. Regressão funcional e de permissões após aplicação e após reversão. Não considerar o ensaio de reversão existente como prova da nova proposta.
Sem migration remota, merge ou WhatsApp real. Etapa aberta.

## Checkpoint da aplicação e reversão independente
Commit 165a5de; CI https://github.com/ViniciusAlvino282/Vinicius-Alvino/actions/runs/46771240616: 11/11 modos e consolidação aprovados. O modo ensaiar-acl-base executou os arquivos candidata-seguranca-aplicar.sql e candidata-seguranca-reverter.sql, comparou snapshots estruturais e de privilégios efetivos após falha injetada e após reversão com COMMIT, e reaplicou o SQL antes dos contratos CRM. A aprovação admite apenas as diferenças de representação ACL previstas no comparador; não comprova igualdade física pós-COMMIT. Artefato do modo: 15552341915. A reversão foi ensaiada antes dos contratos, que aplicam revisões comerciais independentes; ainda não comprova reversão após uso operacional combinado. Pendentes versão e credenciais publicadas Appsmith, consumidores externos e administrativos, validação integrada e autorização de implantação. Nenhuma alteração remota.
