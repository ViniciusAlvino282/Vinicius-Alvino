# Etapa 15 — Grupo 02 — checkpoint 01/12/2026

Base ad28c62; referência homologada 3f3db15; Appsmith 1485312. Status combinado e runs PR vazios; CI não confirmada.

## Inspeção somente leitura
32 nomes / 33 assinaturas do inventário Appsmith rastreados no catálogo remoto, incluindo wrappers privados e crm_curso_salvar_mvp, destino das duas sobrecargas de crm_curso_salvar_form_mvp. Guards de identidade/perfil encontrados diretamente ou no destino. perfil() consulta usuarios_perfis ativo por auth.uid(); não consulta auth.sessions diretamente. Não equivale a teste JWT/HTTP.

Admin exclusivo: alterar_modelo_ativo, atualizar_bot, atualizar_configuracoes_bot, atualizar_configuracoes_sistema, atualizar_parametros_gerais, atualizar_usuario_acesso, cadastrar_bot, consultar_auditoria_acessos, consultar_auditoria_configuracoes, curso_publicacao_mvp, decidir_reinicio_bot, listar_usuarios_acesso (prefixo crm_). Demais 20 nomes permitem administrador/operador, incluindo as duas sobrecargas de salvar_form. Preferências e sessões pessoais filtram auth.uid(); solicitações de reinício filtram solicitante para operador. Verificar contrato de ativação de modelo e projeções to_jsonb de registros completos. Guard de crm_atualizar_usuario_acesso remoto antecede advisory lock; correção candidata previamente homologada localmente, não aplicada nesta sessão.

## Inventário operacional
Criação: 2 concluídas. Participação: 5 concluídas, 8 pendentes, 4 indeterminadas, 1 falha. Total 20; não concluídas 13. Snapshot agregado, não prova preservação. Não reenviar indeterminadas sem reconciliação. Comparar por ID, estado, lease, tentativas, idempotência e histórico em clone isolado, antes/depois da recuperação; preservar escritas comerciais posteriores. Não restaurar checkpoint sobre banco ativo.

## Portões de implantação
- CI do candidato e resultados de regressão pós-COMMIT ainda não confirmados.
- Testes funcionais PowerShell (sucesso, falha de Node, CA inválida, senha vazia, restauração de ambiente) pendentes; script existente revisado, não executado.
- Homologar preservação de operações WhatsApp em laboratório, sem socket real.
- Confirmar versão e chave publicada Appsmith, consumidores externos e preflight TLS direto.
- Não liberar guard nem aplicar migrations remotas sem autorização expressa.

Nenhuma alteração remota Supabase, nenhuma execução WhatsApp, nenhum merge main. Registro parcial de evidências, não pacote homologado.
