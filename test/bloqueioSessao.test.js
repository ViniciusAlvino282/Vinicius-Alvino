import assert from 'node:assert/strict'
import { fork } from 'node:child_process'
import { once } from 'node:events'
import { link, mkdtemp, readFile, rm, writeFile } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import test from 'node:test'
import { bloquearSessao, ErroBloqueioSessao } from '../src/bloqueioSessao.js'

async function pastaDeTeste(t) {
  const pasta = await mkdtemp(join(tmpdir(), 'magika-lock-test-'))
  t.after(() => rm(pasta, { recursive: true, force: true }))
  return pasta
}

const codigoFilho = [
  "const { bloquearSessao } = await import(process.argv[2])",
  "try {",
  "  const liberar = await bloquearSessao(process.argv[3])",
  "  process.once('message', async () => { await liberar(); process.disconnect() })",
  "  process.send('titular')",
  "} catch { process.send('bloqueada', () => process.disconnect()) }"
].join('\n')

function iniciar(pasta) {
  const filho = fork(new URL('./bloqueioSessao.test.js', import.meta.url), [
    new URL('../src/bloqueioSessao.js', import.meta.url).href, pasta
  ], { execArgv: ['--input-type=module', '--eval', codigoFilho], stdio: ['ignore', 'ignore', 'ignore', 'ipc'] })
  const saiu = once(filho, 'exit')
  const resposta = Promise.race([
    once(filho, 'message').then(([status]) => status),
    saiu.then(() => { throw new Error('Subprocesso encerrou antes da resposta') })
  ])
  return { filho, saiu, resposta }
}

test('bloqueio nativo exclui rivais e recupera após morte com um único vencedor', { timeout: 10000 }, async t => {
  const pasta = await pastaDeTeste(t)
  const caminho = join(pasta, '.magika-session.lock')
  const titular = iniciar(pasta)
  t.after(() => titular.filho.kill())
  assert.equal(await titular.resposta, 'titular')
  const segunda = iniciar(pasta)
  assert.equal(await segunda.resposta, 'bloqueada')
  await segunda.saiu
  const protocolo = await readFile(caminho, 'utf8').catch(() => null)
  titular.filho.kill('SIGKILL')
  const [codigo, sinal] = await titular.saiu
  assert(codigo !== 0 || sinal)
  assert.match(await readFile(caminho, 'utf8'), /^magika-session-lock:v1:/)
  if (protocolo) assert.equal(await readFile(caminho, 'utf8'), protocolo)

  const rivais = [iniciar(pasta), iniciar(pasta)]
  t.after(() => { for (const rival of rivais) rival.filho.kill() })
  const respostas = await Promise.all(rivais.map(r => r.resposta))
  assert.deepEqual([...respostas].sort(), ['bloqueada', 'titular'])
  rivais[respostas.indexOf('titular')].filho.send('liberar')
  await Promise.all(rivais.map(r => r.saiu))
  const liberar = await bloquearSessao(pasta)
  await liberar()
})

test('liberação repetida do titular antigo não libera o descritor do novo', async t => {
  const pasta = await pastaDeTeste(t)
  const primeira = await bloquearSessao(pasta)
  await primeira()
  const segunda = await bloquearSessao(pasta)
  try {
    await primeira()
    await assert.rejects(bloquearSessao(pasta), ErroBloqueioSessao)
  } finally {
    await segunda()
  }
})

test('arquivo legado, corrompido e PID declarado sem identidade comprovada são preservados', async t => {
  const pasta = await pastaDeTeste(t)
  const caminho = join(pasta, '.magika-session.lock')
  const liberar = await bloquearSessao(pasta)
  await liberar()
  const protocolo = await readFile(caminho, 'utf8')
  for (const invalido of ['', 'x'.repeat(protocolo.length), JSON.stringify({ pid: process.pid, inicio: 'divergente' })]) {
    await writeFile(caminho, invalido)
    await assert.rejects(bloquearSessao(pasta), ErroBloqueioSessao)
    assert.equal(await readFile(caminho, 'utf8'), invalido)
  }
})


test('interrup??o antes ou logo depois da publica??o do protocolo n?o cria titular falso', async t => {
  const antes = await pastaDeTeste(t)
  const temporario = join(antes, '.magika-session.lock.incompleto.tmp')
  await writeFile(temporario, 'protocolo incompleto')
  const liberarAntes = await bloquearSessao(antes)
  await liberarAntes()
  assert.equal(await readFile(temporario, 'utf8'), 'protocolo incompleto')

  const depois = await pastaDeTeste(t)
  const publicado = join(depois, '.magika-session.lock')
  const pendente = join(depois, '.magika-session.lock.publicacao.tmp')
  await writeFile(pendente, await readFile(join(antes, '.magika-session.lock')))
  await link(pendente, publicado)
  const liberarDepois = await bloquearSessao(depois)
  await liberarDepois()
  assert.deepEqual(await readFile(publicado), await readFile(pendente))
})
