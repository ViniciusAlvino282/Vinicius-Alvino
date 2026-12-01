# Consolidação da Etapa 15 — 01/12/2026

## Evidências e limites
Base oficial: 91 rotinas e 780 objetos comparados anteriormente. Candidatos: 11 migrations operacionais + 25 de integração; 31 contratos de integração, 51 colunas de retorno. Nenhum desses números implica homologação da sequência completa. CI tem 11 modos; status hospedado não confirmado. Ambiente de conversa não possui Docker, psql, postgres ou initdb; cache apt sem candidato PostgreSQL. Não usar Supabase remoto como substituto do laboratório.

## Entregas
- b69a274, 527c142, 08b2ca2, d7efc1c: composição de workers em clone, porta dinâmica, transporte simulado e CI.
- 1b5eebc: ensaio reversível de ACL compara os demais papéis.
- ae5c183/d858105: fixture JWT respeita índice magika_admin_unico; alterna administrador ativo.
- 413f2ca: regras HBA precedem criação do login, valida sintaxe, nega outros bancos e socket. Testes dinâmicos ainda pendentes.

## Critérios para homologação
Executar os 11 modos em laboratório, confirmar resultados do mesmo commit, investigar falhas sem enfraquecer asserções. Confirmar 15 constraints na origem antes e após composição; prova de autenticação SCRAM e negativas; nenhuma operação comercial na origem; encerramento de processos e limpeza do clone/login. Validar ACL e identidade em todas as migrations, inclusive JWT antigo e papéis legítimos. A ponte de Auth dos testes não equivale à homologação GoTrue/PostgREST. Histórico completo de migrations permanece não reconciliado. Nenhuma autorização de implantação, de merge main ou de desbloqueio de INTEGRACAO.

## Pendências
Homologação dinâmica, revisão integral dos runners (incluindo erros de limpeza e segurança), auditoria de identidade posterior, confirmação hospedada, evidências de restauração e concorrência. Não marcar Etapa 15 concluída sem evidências.
