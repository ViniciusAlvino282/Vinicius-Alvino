import { readFile } from 'node:fs/promises'
import { isAbsolute } from 'node:path'
import { pathToFileURL } from 'node:url'

const engine = process.argv[2]
if (!engine || !isAbsolute(engine)) {
  throw new Error('Informe o caminho absoluto do modulo local de PGlite 0.3.14.')
}

const { PGlite } = await import(pathToFileURL(engine).href)
const db = new PGlite('memory://')
const files = [
  './schema_base_supabase.sql',
  './patch_indices_17211011.sql',
  '../migrations/20261117200000_seguranca_remocao_reconciliacao.sql',
  '../migrations/20261117220000_criacao_grupo_whatsapp_por_turma.sql',
  '../migrations/20261117235959_concessoes_confirmacao_reconciliacao_v2.sql',
  '../migrations/20261120120000_idempotencia_inicio_criacao_grupo.sql',
  '../migrations/20261120121000_criacao_grupo_multiplos_participantes.sql',
  './fixtures_concorrencia_local.sql',
  './expiracao_lease_local.sql',
  './reentrada_token_criacao_grupo_local.sql',
  './criacao_multipla_local.sql'
]

try {
  const { rows: [server] } = await db.query(`
    select current_setting('server_version') as versao,
           inet_server_addr() is null as sem_tcp
  `)
  if (!server.sem_tcp) throw new Error('A validacao exige PostgreSQL sem TCP.')
  console.log('PostgreSQL ' + server.versao + ' em memoria, sem TCP.')

  for (const file of files) {
    const sql = await readFile(new URL(file, import.meta.url), 'utf8')
    await db.exec(sql, { onNotice: ({ message }) => {
      if (/^(?:[AB]|Inclusao\/remocao) aprovad[oa]/.test(message)) console.log(message)
    } })
    console.log('OK ' + file)
  }

  const { rows: [after] } = await db.query(`
    select count(*)::int as operacoes from public.operacoes_criacao_grupo_whatsapp
  `)
  if (after.operacoes !== 0) throw new Error('O rollback deixou operacoes de criacao.')
  console.log('Rollback dos cenarios confirmado.')
} finally {
  await db.close()
}
