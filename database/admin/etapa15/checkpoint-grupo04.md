# Etapa 15 — Grupo 04: autorização funcional Appsmith

Base documental ec317e1: quatro workflows concluídos com sucesso (46788582673, 46788582624, 46788582633, 46788582646). Matriz adicionada em 0b630bf, integrada ao modo ensaiar-pacote-crm em 1a3382f, artefato JSON em 8239585. Fixtures corrigidas em ec9af99 (um pedido de reinício pendente por bot) e cb71b4d (publicação retorna void; verificar status persistido).

Escopo: 32 nomes/33 assinaturas, sete contextos (administrador, operador, inativo, desconhecido, authenticated sem identidade, anon com claim sintética, service_role sem identidade). 231 cenários planejados, 54 autorizações e 177 negativas SQLSTATE 42501; controle adicional de sessões e visibilidade dos pedidos de reinício. Cada chamada isolada por savepoint e rollback. Identidades e claims sintéticas; não comprova Auth/PostgREST HTTP ou revogação de JWT real. A matriz reproduz regra atual de ativação de modelo exclusiva de administrador; confirmar regra de negócio antes de promover. Retornos e efeitos funcionais específicos além do controle de acesso exigem os contratos complementares.

CI 46788857084 (8239585) falhou no job ensaiar-pacote-crm, exit code 1; detalhe do erro está no artefato 15559434711, não inspecionado nesta rodada. Correções de fixtures foram feitas por inspeção do catálogo e não constituem diagnóstico comprovado dessa falha. CI corrigida 46788943550 (cb71b4d) iniciada, ainda sem resultado confirmado. Não declarar 231/231 aprovados. Não promover referência homologada por este registro.

Pendente: resultado e eventual correção da matriz; testes HTTP reais em ambiente controlado; preservação individual de operações WhatsApp; preflight TLS; pacote definitivo. Sem alterações Supabase remoto, WhatsApp real, deploy ou merge main.
