import assert from 'node:assert/strict'
import { createHash } from 'node:crypto'
import { mkdirSync, readFileSync, writeFileSync } from 'node:fs'
import { resolve } from 'node:path'
import { pathToFileURL } from 'node:url'
import { gerarCandidatoRegistroEvidenciasNotificacao } from './gerar-candidato-registro-evidencias-notificacao.mjs'

const hash = texto => createHash('sha256').update(texto).digest('hex')
const caminhos = [
  'candidata-recuperacao-journal-notificacao.sql',
  'candidata-consultas-indeterminadas-notificacao.sql',
  'candidata-controles-journal-notificacao.sql'
]

export function gerarCandidatoBlocoA() {
  const base = gerarCandidatoRegistroEvidenciasNotificacao()
  assert.equal(base.manifesto.etapas.length, 49)
  assert.equal(hash(base.sql), base.manifesto.sha256)
  let sql = base.sql
  const etapas = [...base.manifesto.etapas]
  for (const nome of caminhos) {
    const etapa = readFileSync(new URL(nome, import.meta.url), 'utf8').replaceAll('\r\n', '\n')
    assert.ok(etapa.startsWith('BEGIN;\n') && etapa.endsWith('COMMIT;\n'))
    sql = sql.slice(0, -8) + etapa.slice(7)
    etapas.push({ path: 'database/admin/etapa15/' + nome, sha256: hash(etapa) })
  }
  return { sql, manifesto: { ...base.manifesto, referencia: base.manifesto.sha256, etapas, sha256: hash(sql) } }
}

if (process.argv[1] && import.meta.url === pathToFileURL(resolve(process.argv[1])).href) {
  assert.equal(process.argv.length, 3, 'Informe um diretorio de revisao')
  const { sql, manifesto } = gerarCandidatoBlocoA()
  const destino = resolve(process.argv[2])
  mkdirSync(destino, { recursive: true })
  writeFileSync(resolve(destino, 'candidato-bloco-a.sql'), sql, { flag: 'wx' })
  writeFileSync(resolve(destino, 'manifesto-bloco-a.json'), JSON.stringify(manifesto, null, 2) + '\n', { flag: 'wx' })
}
