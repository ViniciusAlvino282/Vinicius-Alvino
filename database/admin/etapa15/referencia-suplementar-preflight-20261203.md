# Referência suplementar de preflight — 03/12/2026

Status: AGUARDANDO_REVISAO_INDEPENDENTE. Autorizado: NÃO. NÃO utilizar este documento como MAGIKA_PREFLIGHT_REFERENCIA.

Coleta por conector somente leitura; consultas independentes, não snapshot transacional único, sem comprovação de TLS direto pelo cliente. Referências publicadas auditadas: backend 1eee7e2946e0a45005a154e99f498e0dc1abae59, frontend 8367a551abb4a2f117f52f0f1c756a9512046ec3. Incremento administrativo local de 55 etapas indisponível. Branch isolada originada de 2c0bdd4; sem merge.

## Inventário observado
- 58 migrations; última 20261130220741.
- Public: 25 tabelas RLS 25/25; magika_private: 5/5. Anon/authenticated sem acesso direto SELECT/INSERT/UPDATE/DELETE/TRUNCATE às 25 públicas.
- SECURITY DEFINER: 40 public e 18 magika_private; todas de postgres e search_path vazio. EXECUTE anon/authenticated/service_role: public 0/17/40; privado 4/18/4. Anon sem USAGE privado; authenticated possui USAGE. Revisar ACL e autorização interna das funções privadas, não inferir exposição só pelo EXECUTE.
- service_role BYPASSRLS, SELECT em 19 públicas, alguma escrita em 19, TRUNCATE em 18; nenhum destes privilégios nas cinco privadas. Papéis magika_* não observados.
- Sete views públicas security_invoker=true, SELECT service_role, sem SELECT anon/authenticated. Seis referenciadas lexicalmente por magika_private.crm_dashboard_snapshot; resumo depende de cinco views. Consumidores externos ainda não confirmados.
- Cron job 1 ativo, expressão 0 11 * * *, gerar_notificacoes_automaticas. Confirmar timezone do scheduler na janela.
- Filas: criação 2 concluídas; inclusão 5 pendentes, 2 concluídas, 3 indeterminadas, 1 falha; remoção 3 pendentes, 3 concluídas, 1 indeterminada; notificações 9 pendentes. Total 29; 17 pendentes, 7 concluídas, 4 indeterminadas, 1 falha. Zero leases vigentes/expirados com token na amostra. Todas as pendentes sem tentativas, todas as indeterminadas com tentativas. Não comprova drenagem nem ausência de efeitos externos.
- Quatro indeterminadas exigem reconciliação autorizada; nove notificações pendentes exigem verificação de vigência/obsolescência antes de retomada.

## Portões independentes
1. Fixar SHA final dos dois repos e variante específica de produção. Não usar manifesto antigo de 43 etapas nem inventário Appsmith fixado em 84fdc38 para aceitar 55 etapas.
2. Confirmar origem, identidade, escopo, versão e mecanismo de suspensão/retomada de cada consumidor. Registrar cron, suspender e drenar somente em janela autorizada.
3. Coletar referência com executor vigente por TLS verify-full, CA confiável, transação REPEATABLE READ READ ONLY; Session Pooler somente coleta. Revisar lista completa ordenada de migrations, sequência candidata e hashes canônicos de schemas, papéis, memberships, objetos, políticas, dependências, migrations e cron. Não aprovar automaticamente.
4. Triar pendências, falhas, leases e indeterminações de TODAS as filas; o avaliador H1 publicado trata histórico/titularidade de criação, não comprova por si só drenagem de inclusão, remoção e notificações.
5. Comprovar backup íntegro e recuperação em clone, preservando efeitos externos. Preservar bloqueio pós-COMMIT 55000; não confundir com reversão integral.
6. Exigir aceite M08, segurança/credenciais, Appsmith publicado, WhatsApp controlado, variante produção homologada, autorização específica de aplicação e retomada. Qualquer evidência faltante mantém NO-GO.

## Teste suplementar
test/portoesPreflightIndependentesM08.test.js: 23 casos sintéticos do avaliador existente, sem conexão remota. Executar node --test test/portoesPreflightIndependentesM08.test.js. Ainda não executados nesta coleta; não equivalem a teste do candidato administrativo, nem aos portões externos. Revisar sobreposição com testes existentes antes de integrar.

Nenhuma mutação no Supabase, Appsmith publicado ou WhatsApp. Não contém dados pessoais, credenciais, IDs operacionais ou hashes canônicos inventados.
