# Etapa 15 — Procedimento candidato de implantação e reversão

Estado: NÃO AUTORIZADO PARA PRODUÇÃO. Última referência integral aprovada: 5d2d346, CI 46773013624. Reversão pós-workers 333084f: 10/11, falha em EXECUTE efetivo de proteger_correlacao_criacao_whatsapp(). Correção f8b3480 pendente de CI.

## Matriz candidata
- anon/authenticated: sem privilégios diretos nas 30 tabelas analisadas; RPCs conforme autorização de negócio.
- service_role: revogar DELETE/TRUNCATE em 18 tabelas; conservar demais privilégios conforme catálogo e contratos.
- Nove funções privadas: remover EXECUTE de PUBLIC, preservar consumidores necessários, remover EXECUTE authenticated de auditar_preferencias_usuario().
- magika_executor_notificacoes: NOLOGIN, NOINHERIT, NOBYPASSRLS, sem privilégios administrativos, sem membros operacionais, USAGE restrito, seis funções efetivas, SELECT por coluna em 11 tabelas, UPDATE status em duas, INSERT por coluna em duas; políticas RLS restritas; proprietário de gerar_notificacoes_automaticas.
- postgres: administração e consumidor cron job 1, 11h GMT (08h Recife), 18 execuções bem-sucedidas no histórico consultado.

## Portões obrigatórios (não atendidos integralmente)
1. CI final 11/11 e consolidação; verificar reversão pós-workers, dados e contratos.
2. Confirmar versão publicada Appsmith e tipo da chave efetiva sem expor segredo; testar admin e operador.
3. Inventariar consumidores externos, incluindo conexões diretas e tarefas administrativas. Logs de 30/11 UTC: 908 registros, 718 RPC (712 POST), 183 Auth, 7 outros; nenhuma requisição DELETE ou REST direto a tabelas/views. Amostra não prova ausência de consumidores. Janela anterior móvel: 146 registros; não somar por possível sobreposição.
4. Reextrair catálogo remoto e comparar ACL, objetos, políticas, proprietários, papéis, grants por coluna, memberships, dependências e histórico de migrations. Confirmar que o trigger corrigido pertence a migration ainda não aplicada; não editar migration já aplicada em produção.
5. Aprovar sequência exata de migrations e candidato de segurança, validar capacidade de recuperação e janela fora do cron; suspender workers e entradas concorrentes de forma controlada, sem perder operações pendentes.
6. Preparar versão específica de produção com guard explícito de projeto/banco e identidade, revisão independente e ensaio equivalente. Os arquivos candidata-seguranca-aplicar.sql e candidata-seguranca-reverter.sql são exclusivos do laboratório: não remover guard nem executar diretamente no remoto.
7. Obter autorização explícita antes de qualquer mutação remota.

## Execução proposta após todos os portões
Registrar checkpoint de catálogo, contagem e estado operacional, sem exportar segredos. Aplicar DDL transacional aprovado com timeout, verificar invariantes antes do COMMIT; erro implica ROLLBACK. Após commit, verificar RPCs, ACL efetiva, RLS, autenticação admin/operador, fila e cron; retomar workers gradualmente. Não provocar envio WhatsApp real como teste de banco. Monitorar erros e duplicidade.

## Reversão
Antes de COMMIT: rollback transacional. Após COMMIT: suspender consumidores e executar reversão específica homologada para a versão implantada, preservando migrations comerciais e dados. Comparar catálogo e privilégios efetivos, conferir contagens/hashes e contratos; ACL NULL materializada pode ser funcionalmente equivalente, mas documentar diferença. Qualquer divergência inesperada bloqueia retomada. Reversão de efeitos externos WhatsApp não é coberta pela reversão SQL. Escalar para recuperação autorizada caso reversão falhe.

## Evidências
- CI CRM: https://github.com/ViniciusAlvino282/Vinicius-Alvino/actions/runs/46773013624
- CI workers reprovada: https://github.com/ViniciusAlvino282/Vinicius-Alvino/actions/runs/46773193352 ; artefato 15553747152.
- Correção trigger f8b3480.
