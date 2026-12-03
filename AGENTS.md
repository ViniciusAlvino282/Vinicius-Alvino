# Magika CRM — Instrucoes de desenvolvimento

## Referencia inicial
- Branch: fix/preflight-session-pooler
- Checkpoint homologado inicial: adf9623
- Candidato SQL: 49 etapas.
- CI anterior: 5 workflows e 14 modos PostgreSQL aprovados.
- Baseline local Windows / Node 26: 306 aprovados, 2 ignorados, 0 falhas.
- Implantacao: NO-GO.

## Restricoes obrigatorias
- Preservar main e master.
- Nao realizar merge ou force push.
- Nao modificar Supabase remoto.
- Nao modificar Appsmith publicado.
- Nao enviar mensagens reais pelo WhatsApp.
- Nao executar workers reais.
- Nao utilizar dados ou credenciais de producao.
- Utilizar exclusivamente ambientes descartaveis e dados sinteticos.
- Preservar regras de negocio e controles de seguranca.
- Nao remover testes para aprovar a CI.
- Nao liberar implantacao remota.

## Economia de contexto
- Ler somente arquivos relevantes para a atividade.
- Reaproveitar implementacoes, fixtures e executores existentes.
- Utilizar rg, git diff e scripts para buscas deterministicas.
- Nao reproduzir arquivos extensos ou logs completos.
- Registrar logs completos fora do repositorio.
- Retornar apenas resumos e falhas pertinentes.
- Executar testes direcionados antes da regressao integral.
- Nao repetir auditorias ja homologadas sem justificativa.
- Evitar subagentes quando nao houver beneficio concreto.
- Nao reconstruir laboratorios existentes.

## Ambiente local
- Windows 11, PowerShell, Ryzen 5 5600, 16 GB RAM.
- Docker Linux com aproximadamente 7,7 GiB de RAM.
- Preferir testes pesados sequenciais.
- Node local 26; CI PostgreSQL Node 22.
- GitHub CLI: C:\Program Files\GitHub CLI\gh.exe
- Logs: C:\Projetos\Magika-CRM\logs
- Preservar containers e volumes preexistentes.
- Nao utilizar docker system prune.

## Homologacao
- Reaproveitar database/tests/run_catalogo_crm_etapa14.mjs.
- Consultar homologacao-catalogo-etapa15.yml.
- Confirmar isolamento antes de executar testes SQL.
- Validar cada incremento com testes pertinentes.
- Executar regressao integral no candidato final.
- Registrar testes aprovados, falhas e ignorados.
- Nao confundir implementacao com homologacao.

## Continuidade
- Confirmar HEAD e status antes de modificar arquivos.
- Preservar alteracoes concorrentes.
- Registrar checkpoints pequenos e verificaveis.
- Reutilizar documentacao versionada existente.
- Manter matriz C21-C34 atualizada.
- Registrar proxima atividade concreta.
- Avancar autonomamente dentro do escopo autorizado.
- Solicitar intervencao apenas diante de dependencia incontornavel.
