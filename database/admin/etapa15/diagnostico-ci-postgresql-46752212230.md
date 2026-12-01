# Diagnostico da homologacao PostgreSQL — 01/12/2026

Run 46752212230, commit 0208a8895c1778adaa6992e616b1ee3ea6fc3bbc. Cinco artefatos de falha recuperados e respectivos SHA-256 conferidos. Todos confirmaram equivalencia estrutural da base antes do erro.

| Modo | Artefato | Causa |
|---|---|---|
| ensaiar-acl-base | 15543103111 | SQL corrompido em ensaio-revogacao-execute-privado.sql |
| integracao-identidade | 15544315153 | DO com delimitador invalido no teste JWT |
| ensaiar-workers-candidato | 15544320151 | Assercao de lease anterior ao contrato atual de remocao |
| integracao-contratos | 15543153069 | FK curso_materiais_curso_id_fkey atravessa escopo |
| integracao-composicao | 15544260062 | Mesmo bloqueio de escopo |

Correcoes publicadas: 11133e0, 3adf782, 6739810. Aguardam CI; sem afirmar aprovacao. A revisao do lease distingue remocao antes e depois de chamada externa; nao altera RPC. Os outros quatro relacionamentos diretos no catalogo sao curso_midias -> cursos, curso_modulos -> cursos, cursos -> curso_categorias, turma_encontros -> turmas. Revisar dependencias transitivas (curso_aulas, materiais e encontros), consultas CRM, fixtures, limpeza e constraints antes de ampliar escopo. Nao ignorar FKs nem remover guardas.

Ultima auditoria estatica hospedada aprovada: run 46751940370, commit 47c4409, 43 testes exigidos pelo workflow. Homologacao dinamica anterior: seis de onze modos aprovados. Nenhuma autorizacao de deploy, main ou INTEGRACAO. Atualizacao das Actions pendente.
