import assert from 'node:assert/strict'
import { createHash } from 'node:crypto'
import { readFileSync } from 'node:fs'
import { gerarCandidatoOperacoesAdministrativas } from '../admin/etapa15/gerar-candidato-operacoes-administrativas.mjs'
import { gerarCandidatoBlocoB } from '../admin/etapa15/gerar-candidato-bloco-b.mjs'

const hash = texto => createHash('sha256').update(texto).digest('hex')
const candidato = gerarCandidatoOperacoesAdministrativas()
const base = gerarCandidatoBlocoB()
const { sql, reversao, manifesto } = candidato
assert.deepEqual(gerarCandidatoOperacoesAdministrativas(), candidato)
assert.equal(manifesto.etapas.length, 55)
assert.equal(new Set(manifesto.etapas.map(e => e.path)).size, 55)
assert.deepEqual(manifesto.etapas.slice(0, 53), base.manifesto.etapas)
assert.deepEqual(manifesto.etapas.slice(53).map(e => e.path), [
  'database/admin/etapa15/candidata-nucleo-ativacao-administrativa.sql',
  'database/admin/etapa15/candidata-operacoes-administrativas.sql'
])
assert.equal(manifesto.referencia, hash(base.sql))
assert.equal(manifesto.sha256, hash(sql))
assert.equal(manifesto.reversaoPosCommit.sha256, hash(reversao))
assert.equal(manifesto.status, 'BLOQUEADO')
assert.equal(manifesto.aptoParaImplantacao, false)
assert.equal(manifesto.reversaoPosCommit.status, 'BLOQUEADA')
assert.match(sql, /^BEGIN;\nDO \$\$ BEGIN RAISE EXCEPTION 'PACOTE OPERACIONAL BLOQUEADO/)
assert.equal(sql.match(/^BEGIN;$/gm).length, 1)
assert.equal(sql.match(/^COMMIT;$/gm).length, 1)
assert.equal(reversao, base.reversao)
for (const etapa of manifesto.etapas) {
  assert.match(etapa.path, /^database\/(admin|migrations|revisoes)\/(?:[A-Za-z0-9_-]+\/)*[A-Za-z0-9_.-]+\.sql$/)
  const fonte = readFileSync(new URL('../../' + etapa.path, import.meta.url), 'utf8').replaceAll('\r\n', '\n')
  assert.equal(hash(fonte), etapa.sha256, etapa.path)
}
console.log(JSON.stringify({ etapas: manifesto.etapas, sha256: manifesto.sha256,
  reversao: manifesto.reversaoPosCommit, referencia: manifesto.referencia,
  status: manifesto.status, aptoParaImplantacao: manifesto.aptoParaImplantacao }, null, 2))
console.log('OK 55 etapas, ordem, hashes, determinismo e bloqueios do candidato administrativo')
