import assert from 'node:assert/strict'
import { spawn } from 'node:child_process'
import { randomBytes, randomUUID } from 'node:crypto'
import { once } from 'node:events'
import { createInterface } from 'node:readline'
import { fileURLToPath } from 'node:url'
import {
  criarCredenciaisTransporte, criarServidorWhatsAppSimulado, criarTransporteWhatsAppSimulado
} from '../../src/transporteWhatsAppSimulado.js'

const [modo, argumento, rota] = process.argv.slice(2)
const marcador = () => randomBytes(32).toString('hex')

async function sondar(porta, caminho = '/') {
  assert.ok(Number.isInteger(porta) && porta > 0 && porta <= 65535)
  assert.ok(caminho === '/' || /^\/[0-9a-f-]{36}\/criar\/[0-9a-f-]{36}$/.test(caminho))
  const negativas = []
  for (const headers of [{}, { authorization: `Bearer ${marcador()}` }]) {
    try {
      const resposta = await fetch(`http://127.0.0.1:${porta}${caminho}`, {
        method: 'POST', headers, redirect: 'error', signal: AbortSignal.timeout(3000)
      })
      negativas.push(resposta.status)
      await resposta.body?.cancel().catch(() => {})
    } catch {
      negativas.push(null)
    }
  }
  return negativas
}

async function servir(protegido = false) {
  const entrada = createInterface({ input: process.stdin })
  const linhas = entrada[Symbol.asyncIterator]()
  const { value } = await linhas.next()
  const credenciais = criarCredenciaisTransporte(JSON.parse(value))
  const servidor = criarServidorWhatsAppSimulado({
    credenciais, autoridade: { criar: (_execucao, id) => ({ id }) }
  })
  servidor.listen(0, '127.0.0.1')
  let descendente
  let limite
  try {
    await once(servidor, 'listening')
    if (protegido) {
      descendente = spawn(process.execPath, ['-e', 'setTimeout(() => {}, 70000)'], {
        env: {}, stdio: 'ignore', windowsHide: true
      })
      await once(descendente, 'spawn')
      limite = setTimeout(() => entrada.close(), 65000)
    }
    console.log(protegido ? `${servidor.address().port} ${descendente.pid}` : servidor.address().port)
    await linhas.next()
  } finally {
    clearTimeout(limite)
    descendente?.kill()
    credenciais.revogar()
    entrada.close()
    servidor.close()
    servidor.closeAllConnections()
  }
}

async function executar(encerramento) {
  const token = marcador()
  const execucaoId = randomUUID()
  const id = randomUUID()
  const filho = spawn(process.execPath, [fileURLToPath(import.meta.url), 'servidor'], {
    env: {}, stdio: ['pipe', 'pipe', 'pipe'], windowsHide: true
  })
  const fim = once(filho, 'close')
  const limite = setTimeout(() => filho.kill(), 75_000)
  const linhas = createInterface({ input: filho.stdout })
  let stdout = ''
  let stderr = ''
  filho.stdout.setEncoding('utf8').on('data', parte => { stdout += parte })
  filho.stderr.setEncoding('utf8').on('data', parte => { stderr += parte })
  filho.stdin.on('error', () => filho.kill())
  try {
    const pronto = once(linhas, 'line', { signal: AbortSignal.timeout(5000) })
    filho.stdin.write(JSON.stringify({ token, execucaoId, titularId: id, expiraEm: Date.now() + 90_000 }) + '\n')
    const [valor] = await Promise.race([pronto, fim.then(() => [])])
    const porta = Number(valor)
    assert.deepEqual(await sondar(porta), [401, 401])
    const cliente = criarTransporteWhatsAppSimulado({ porta, token })
    assert.deepEqual(await cliente.criar(execucaoId, id), { id })
    console.log(JSON.stringify({ evento: 'pronto', porta, pid: filho.pid, autorizado: 200, negativasLocais: [401, 401] }))
    if (encerramento === 'manual') {
      const consoleLocal = createInterface({ input: process.stdin })
      try { await consoleLocal.question('Pressione Enter após a sondagem cruzada (até 75 s).\n', { signal: AbortSignal.timeout(65_000) }) }
      finally { consoleLocal.close() }
    }
    if (encerramento === 'abrupto') assert.ok(filho.kill())
    else filho.stdin.end()
    const [codigo, sinal] = await fim
    if (encerramento === 'abrupto') assert.ok(sinal || codigo !== 0)
    else assert.equal(codigo, 0)
    assert.equal(stdout.trim(), String(porta))
    assert.equal(stderr, '')
    await assert.rejects(fetch(`http://127.0.0.1:${porta}/`, {
      signal: AbortSignal.timeout(3000)
    }), erro => erro.cause?.code === 'ECONNREFUSED')
    console.log(JSON.stringify({ evento: 'limpo', encerramento }))
  } finally {
    clearTimeout(limite)
    filho.kill()
    await fim
  }
}

try {
  if (modo === 'servidor' || modo === 'protegido') await servir(modo === 'protegido')
  else if (modo === 'sondar') {
    const negativas = await sondar(Number(argumento), rota)
    console.log(JSON.stringify({ evento: 'sondagem', negativas }))
    if (negativas.some(status => status !== 401)) process.exitCode = 1
  } else if (['eof', 'abrupto', 'manual'].includes(modo)) await executar(modo)
  else throw new Error()
} catch {
  console.error('Ensaio IPC falhou ou ficou inconclusivo.')
  process.exitCode = 1
}
