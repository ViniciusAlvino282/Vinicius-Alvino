import assert from 'node:assert/strict'
import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import test from 'node:test'
import { consolidarCatalogo, modosCatalogo } from '../database/tests/consolidar_catalogo_etapa15.mjs'

const sha = 'a'.repeat(40)
const [primeiro, segundo] = modosCatalogo
const consolidar = { name: 'consolidar', head_sha: sha }

function job(modo, conclusion = 'success') {
  return { name: `catalogo (${modo})`, head_sha: sha, conclusion }
}

function preparar(t) {
  const pasta = mkdtempSync(join(tmpdir(), 'magika-consolidar-'))
  t.after(() => rmSync(pasta, { recursive: true, force: true }))
  const primeira = [consolidar, ...modosCatalogo.map(modo => job(modo))]
  function gravar(modo, tentativa, alteracoes = {}) {
    const destino = join(pasta, `homologacao-${modo}-tentativa-${tentativa}`)
    mkdirSync(destino, { recursive: true })
    const conteudo = typeof alteracoes === 'string' ? alteracoes
      : JSON.stringify({ modo, tentativa, commit: sha, exit_code: 0, ...alteracoes })
    writeFileSync(join(destino, 'resultado.json'), conteudo)
  }
  for (const modo of modosCatalogo) gravar(modo, 1)
  return {
    gravar,
    executar: (recente, matriz = 'success', tentativa = 10) => consolidarCatalogo({
      sha, tentativa: recente ? tentativa : 1, matriz, pasta,
      jobsDaTentativa: async numero => numero === 1 ? primeira : numero === tentativa ? recente : []
    })
  }
}

const modosObrigatorios = [
  'preflight-workers-base',
  'ensaiar-acl-base',
  'ensaiar-workers-candidato',
  'concorrencia-renovacao',
  'concorrencia-compensacao',
  'concorrencia-correlacao',
  'ensaiar-reversao-candidata',
  'integracao-identidade',
  'integracao-revogacao',
  'integracao-contratos',
  'integracao-composicao',
  'ensaiar-administrador-restrito',
  'ensaiar-pacote-crm',
  'integracao-appsmith-runtime',
  'ensaiar-candidato-operacoes-administrativas',
  'integracao-operacoes-administrativas'
]

test('exige os 16 modos obrigatorios, sem omissao ou duplicidade', () => {
  assert.equal(new Set(modosCatalogo).size, modosCatalogo.length)
  assert.deepEqual([...modosCatalogo].sort(), [...modosObrigatorios].sort())
})

test('aprova todos os modos obrigatorios da primeira tentativa', async t => {
  const resultado = await preparar(t).executar()
  assert.equal(resultado.aprovado, true)
  assert.deepEqual(resultado.resultados.map(r => r.modo).sort(), [...modosObrigatorios].sort())
  assert.ok(resultado.resultados.every(r => r.commit === sha && r.tentativa === 1 && r.exit_code === 0 && r.conclusao_job === 'success'))
})

for (const modo of ['ensaiar-candidato-operacoes-administrativas', 'integracao-operacoes-administrativas']) {
  test(`recusa ausencia de evidencia administrativa: ${modo}`, async t => {
    const { executar } = preparar(t)
    const resultado = await executar([consolidar, job(modo)])
    assert.equal(resultado.aprovado, false)
    assert.equal(resultado.resultados.find(r => r.modo === modo).exit_code, null)
  })
}

test('usa o job mais recente na reexecucao seletiva e preserva os modos que nao rodaram', async t => {
  const { gravar, executar } = preparar(t)
  gravar(primeiro, 9, { exit_code: 1 })
  gravar(primeiro, 10)
  const resultado = await executar([consolidar, job(primeiro)])
  assert.equal(resultado.aprovado, true)
  assert.equal(resultado.resultados.find(r => r.modo === primeiro).tentativa, 10)
  assert.equal(resultado.resultados.find(r => r.modo === segundo).tentativa, 1)
})

for (const [cenario, alteracoes] of [
  ['ausente', undefined],
  ['JSON inválido', '{'],
  ['SHA divergente', { commit: 'b'.repeat(40) }],
  ['modo divergente', { modo: segundo }],
  ['tentativa divergente', { tentativa: 1 }],
  ['código de saída inválido', { exit_code: '0' }]
]) {
  test(`recusa evidência ${cenario} mesmo com sucesso anterior`, async t => {
    const { gravar, executar } = preparar(t)
    if (alteracoes !== undefined) gravar(primeiro, 10, alteracoes)
    const resultado = await executar([consolidar, job(primeiro)])
    assert.equal(resultado.aprovado, false)
    assert.equal(resultado.resultados[0].tentativa, 10)
    assert.equal(resultado.resultados[0].exit_code, null)
  })
}

test('recusa matriz reprovada com evidencias aprovadas', async t => {
  assert.equal((await preparar(t).executar(undefined, 'failure')).aprovado, false)
})

test('recusa job reprovado mesmo com artefato de saida zero', async t => {
  const { gravar, executar } = preparar(t)
  gravar(primeiro, 10)
  assert.equal((await executar([consolidar, job(primeiro, 'failure')])).aprovado, false)
})

test('recusa tentativa que a API ainda nao confirmou', async t => {
  await assert.rejects(preparar(t).executar([]), /não confirmou/)
})
