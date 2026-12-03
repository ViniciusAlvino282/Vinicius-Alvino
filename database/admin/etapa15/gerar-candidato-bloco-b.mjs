import assert from 'node:assert/strict'
import { createHash } from 'node:crypto'
import { mkdirSync, readFileSync, writeFileSync } from 'node:fs'
import { resolve } from 'node:path'
import { pathToFileURL } from 'node:url'
import { gerarCandidatoBlocoA } from './gerar-candidato-bloco-a.mjs'

export function gerarCandidatoBlocoB() {
  const base = gerarCandidatoBlocoA()
  const nome = 'candidata-custodia-journal-notificacao.sql'
  const hash = texto => createHash('sha256').update(texto).digest('hex')
  const etapa = readFileSync(new URL(nome, import.meta.url), 'utf8').replaceAll('\r\n', '\n')
  assert.equal(base.manifesto.etapas.length, 52)
  assert.equal(base.manifesto.sha256, hash(base.sql))
  assert.ok(etapa.startsWith('BEGIN;\n') && etapa.endsWith('COMMIT;\n'))
  const sql = base.sql.slice(0, -8) + etapa.slice(7)
  const etapas = [...base.manifesto.etapas, { path: 'database/admin/etapa15/' + nome, sha256: hash(etapa) }]
  const pathReversao = 'bloqueio-reversao-candidata-bloco-b.sql'
  const reversao = readFileSync(new URL(pathReversao, import.meta.url), 'utf8').replaceAll('\r\n', '\n')
  return { sql, reversao, manifesto: {
    ...base.manifesto, referencia: base.manifesto.sha256, etapas, sha256: hash(sql),
    reversaoPosCommit: { status: 'BLOQUEADA', path: 'database/admin/etapa15/' + pathReversao, sha256: hash(reversao) }
  } }
}

if (process.argv[1] && import.meta.url === pathToFileURL(resolve(process.argv[1])).href) {
  assert.equal(process.argv.length, 3, 'Informe um diretorio de revisao')
  const { sql, reversao, manifesto } = gerarCandidatoBlocoB()
  const destino = resolve(process.argv[2])
  mkdirSync(destino, { recursive: true })
  writeFileSync(resolve(destino, 'candidato-bloco-b.sql'), sql, { flag: 'wx' })
  writeFileSync(resolve(destino, 'reversao-bloco-b.sql'), reversao, { flag: 'wx' })
  writeFileSync(resolve(destino, 'manifesto-bloco-b.json'), JSON.stringify(manifesto, null, 2) + '\n', { flag: 'wx' })
}
