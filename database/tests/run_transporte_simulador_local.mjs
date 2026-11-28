import assert from 'node:assert/strict'
import { spawn } from 'node:child_process'
import { randomBytes, randomUUID } from 'node:crypto'
import { once } from 'node:events'
import { createInterface } from 'node:readline'
import { fileURLToPath } from 'node:url'

const entrada = createInterface({ input: process.stdin })
const { value: linha } = await entrada[Symbol.asyncIterator]().next()
entrada.close()
const config = JSON.parse(linha)
const { execucaoId, titularId } = config
const token = randomBytes(32).toString('hex')
const arquivo = fileURLToPath(new URL('../../src/servidorWhatsAppSimulado.js', import.meta.url))
function iniciarAutoridade(senha, erros) {
  const processo = spawn(process.execPath, [arquivo], {
    stdio: ['pipe', 'pipe', erros], env: {}, windowsHide: true
  })
  processo.stdin.end(JSON.stringify({
    ...config, senha, porta: 0, execucaoId, titularId, token, expiraEm: Date.now() + 60_000
  }) + '\n')
  return processo
}

const senhaInvalida = iniciarAutoridade('0'.repeat(64), 'ignore')
try {
  const [codigo] = await Promise.race([
    once(senhaInvalida, 'exit'),
    once(senhaInvalida.stdout, 'data').then(() => {
      throw new Error('A autoridade iniciou com uma senha inválida.')
    })
  ])
  assert.equal(codigo, 1)
} finally {
  senhaInvalida.kill()
}

const servidor = iniciarAutoridade(config.senha, 'inherit')
const encerramento = once(servidor, 'exit')
const saida = createInterface({ input: servidor.stdout })
try {
  const porta = await Promise.race([
    once(saida, 'line').then(([valor]) => Number(valor)),
    encerramento.then(() => { throw new Error('Autoridade PostgreSQL não iniciou.') })
  ])
  const modulo = new URL('../../src/transporteWhatsAppSimulado.js', import.meta.url).href
  const executor = spawn(process.execPath, ['--input-type=module', '-e', `
    import assert from 'node:assert/strict'
    import { createInterface } from 'node:readline'
    import { randomUUID } from 'node:crypto'
    import { criarTransporteWhatsAppSimulado } from ${JSON.stringify(modulo)}
    const entrada = createInterface({ input: process.stdin })
    const { value: linha } = await entrada[Symbol.asyncIterator]().next()
    entrada.close()
    const config = JSON.parse(linha)
    const transporte = criarTransporteWhatsAppSimulado(config)
    const jid = 'mg-int-' + randomUUID() + '@g.us'
    assert.equal(await transporte.consultar(config.execucaoId, jid), null)
    await assert.rejects(transporte.observar(config.execucaoId, randomUUID()), /502/)
    await assert.rejects(transporte.consultar(randomUUID(), jid), /404/)
    await assert.rejects(transporte.criar(config.execucaoId, randomUUID()), /502/)
  `], { stdio: ['pipe', 'inherit', 'inherit'], env: {}, windowsHide: true })
  executor.stdin.end(JSON.stringify({ porta, execucaoId, token }) + '\n')
  const [codigo] = await once(executor, 'exit')
  assert.equal(codigo, 0)
  console.log('Executor e autoridade em processos independentes. Transporte consultou o PostgreSQL com o login delegado.')
} finally {
  servidor.kill()
  await encerramento
}
