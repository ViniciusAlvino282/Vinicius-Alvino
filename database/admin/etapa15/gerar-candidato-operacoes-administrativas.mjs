import assert from 'node:assert/strict'
import { createHash } from 'node:crypto'
import { mkdirSync, readFileSync, writeFileSync } from 'node:fs'
import { resolve } from 'node:path'
import { pathToFileURL } from 'node:url'
import { gerarCandidatoBlocoB } from './gerar-candidato-bloco-b.mjs'

const hash = texto => createHash('sha256').update(texto).digest('hex')
export const etapasAdministrativas = [
  'candidata-nucleo-ativacao-administrativa.sql',
  'candidata-operacoes-administrativas.sql'
]

export function gerarCandidatoOperacoesAdministrativas() {
  const base = gerarCandidatoBlocoB()
  assert.equal(base.manifesto.etapas.length, 53)
  assert.equal(hash(base.sql), '46794e1cfbd3d5fe7db3b186b40b548a7797bc55adffdcdf0621ab75d1ed51d1')
  const etapas = etapasAdministrativas.map(nome => {
    const fonte = readFileSync(new URL(nome, import.meta.url), 'utf8').replaceAll('\r\n', '\n')
    assert.ok(fonte.startsWith('BEGIN;\n') && fonte.endsWith('COMMIT;\n'))
    return { path: 'database/admin/etapa15/' + nome, sha256: hash(fonte), corpo: fonte.slice(7, -8) }
  })
  const sql = base.sql.slice(0, -8) + etapas.map(etapa => 'SET LOCAL search_path TO DEFAULT;\n' + etapa.corpo).join('') + 'COMMIT;\n'
  return { sql, reversao: base.reversao, manifesto: {
    ...base.manifesto, referencia: base.manifesto.sha256,
    etapas: [...base.manifesto.etapas, ...etapas.map(({ path, sha256 }) => ({ path, sha256 }))],
    sha256: hash(sql)
  } }
}

if (process.argv[1] && import.meta.url === pathToFileURL(resolve(process.argv[1])).href) {
  assert.equal(process.argv.length, 3, 'Informe um diretorio de revisao')
  const { sql, reversao, manifesto } = gerarCandidatoOperacoesAdministrativas()
  const destino = resolve(process.argv[2])
  mkdirSync(destino, { recursive: true })
  writeFileSync(resolve(destino, 'candidato-operacoes-administrativas.sql'), sql, { flag: 'wx' })
  writeFileSync(resolve(destino, 'reversao-operacoes-administrativas.sql'), reversao, { flag: 'wx' })
  writeFileSync(resolve(destino, 'manifesto-operacoes-administrativas.json'), JSON.stringify(manifesto, null, 2) + '\n', { flag: 'wx' })
}
