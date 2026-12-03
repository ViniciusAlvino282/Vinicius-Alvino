# Parecer técnico interno — Magika CRM — 03/12/2026

**Situação:** homologação funcional laboratorial aprovada no checkpoint de referência, fechamento técnico condicionado à validação da limpeza rastreável. **Implantação NO-GO.**

## Referência funcional

- Branch: `fix/preflight-session-pooler`.
- SHA homologado: `01936e3321a6da0614c4d46ed45853077f20c782`.
- CI: cinco workflows aprovados; catálogo PostgreSQL 14/14 e consolidação aprovados (run 47127163261).
- Evidências locais relatadas: 308 testes Node aprovados, zero falhas, dois condicionais ignorados na suíte padrão; ambos os condicionais aprovados separadamente. Concorrência de renovação, integração de identidade e administrador restrito: cada execução com tests 1, pass 1, fail 0, skipped 0.
- Rodada local integral: 14/14 modos PostgreSQL aprovados.
- Logs: `C:/Projetos/Magika-CRM/logs/catalogo-local-20261203-112907-7e539cb4`.
- Candidato bloqueado: 53 etapas; SHA-256 de aplicação `46794e1cfbd3d5fe7db3b186b40b548a7797bc55adffdcdf0621ab75d1ed51d1`. Conferência de 53 hashes e dois artefatos registrada em `C:/Projetos/Magika-CRM/logs/catalogo-c5-20261203-112300`.

## C4 — decisão formal

O artefato de reversão pós-COMMIT do candidato de 53 etapas recusa a operação com SQLSTATE 55000. Este bloqueio é a alternativa segura à reversão destrutiva, **não uma reversão pós-COMMIT efetiva nem uma compensação abrangente**. O rollback transacional por falha injetada foi aprovado. O ensaio de administrador restrito comparou o snapshot de segurança antes e depois da recusa; o clone histórico comparou oito tabelas e o catálogo estrutural, preservando contratos, permissões e registros. Reversões específicas anteriormente homologadas continuam limitadas aos seus respectivos escopos. Não remover o bloqueio, nem restaurar automaticamente um backup anterior à reserva ou sem correlação, nem reativar consumidores na incerteza. Uma compensação de produção exige análise e autorização próprias.

## C2 — ocorrência residual e correção preventiva

Inspeção local reportada: cinco containers preexistentes e seis redes conhecidas preservados; nenhum container de ensaio remanescente. Volume anônimo 6ca88d833fd9…e220b09bf4, 46 MB, PGDATA e postmaster.pid presentes, criado 03/12/2026 às 11:32:49 BRT, sem vínculo atual. Eventos Docker não retornaram a origem. **Preservar o volume; não excluir, não executar prune e não presumir origem ou conteúdo comercial.** Esta exceção permanece registrada no Trello, card GQjkzIgp.

A correção preventiva posterior ao checkpoint funcional utiliza volume PGDATA nomeado por execução, etiquetas, confirmação de propriedade antes da remoção, verificação de ausência, falha explícita de limpeza, permissão 600 para dumps sintéticos e verificação da remoção. Serviços/rede do backend recebem identificação e verificação de limpeza. Cinco testes unitários do novo auxiliar foram incluídos. Não há garantia de apagamento físico seguro; não utilizar material criptográfico real. A correção ainda precisa de homologação direcionada e CI da referência final.

## Portões restantes

1. Validar localmente a limpeza rastreável, seus testes negativos e o descarte dos novos artefatos; confirmar CI da nova referência.
2. Manter a ocorrência do volume antigo como exceção não resolvida, separada da validação da nova execução. Não afirmar que foi descartado.
3. Consolidar parecer final e Trello, sem repetir a regressão anterior apenas para recuperar logs já existentes; se a CI final revelar regressão, tratar o caso.
4. Homologar Appsmith publicado, consumidores externos, evidências de WhatsApp em janela controlada e preflight do destino, sob autorização separada.
5. Tratar possível exposição de credencial no Trello com autorização apropriada.

Sem autorização para Supabase remoto, Appsmith publicado, WhatsApp real, merge ou implantação. **NO-GO.**
