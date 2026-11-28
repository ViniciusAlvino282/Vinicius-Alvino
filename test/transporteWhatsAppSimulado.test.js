import assert from 'node:assert/strict'
import { spawn } from 'node:child_process'
import { randomBytes, randomUUID } from 'node:crypto'
import { once } from 'node:events'
import { createInterface } from 'node:readline'
import test from 'node:test'
import { criarCredenciaisTransporte, criarServidorWhatsAppSimulado, criarTransporteWhatsAppSimulado } from '../src/transporteWhatsAppSimulado.js'

test('transporte autentica e limita o escopo em processo independente', async t => {
  const token = randomBytes(32).toString('hex')
  const execucaoId = randomUUID()
  const operacao = randomUUID()
  const url = new URL('../src/transporteWhatsAppSimulado.js', import.meta.url)
  const processo = spawn(process.execPath, ['--input-type=module', '-e', `
    import { createInterface } from 'node:readline'
    import { criarCredenciaisTransporte, criarServidorWhatsAppSimulado } from ${JSON.stringify(url.href)}
    const entrada = createInterface({ input: process.stdin })
    entrada.once('line', linha => {
      entrada.close()
      const config = JSON.parse(linha)
      const autoridade = {
        criar: (execucaoId, id) => ({ execucaoId, id }),
        consultar: (_execucaoId, jid) => ({ id: jid }),
        alterar: (_execucaoId, id, acao) => ({ id, acao }),
        observar: () => { throw new Error('credencial privada') }
      }
      const servidor = criarServidorWhatsAppSimulado({ credenciais: criarCredenciaisTransporte(config), autoridade })
      servidor.listen(0, '127.0.0.1', () => console.log(servidor.address().port))
    })
  `], { env: {}, stdio: ['pipe', 'pipe', 'inherit'], windowsHide: true })
  const encerramento = once(processo, 'exit')
  t.after(async () => {
    processo.kill()
    await encerramento
  })
  const saida = createInterface({ input: processo.stdout })
  processo.stdin.end(JSON.stringify({ execucaoId, titularId: randomUUID(), token, expiraEm: Date.now() + 60_000 }) + '\n')
  const porta = await Promise.race([
    once(saida, 'line').then(([valor]) => Number(valor)),
    encerramento.then(() => { throw new Error('Processo da autoridade encerrou prematuramente.') })
  ])
  const transporte = criarTransporteWhatsAppSimulado({ porta, token })
  const estranho = criarTransporteWhatsAppSimulado({ porta, token: randomBytes(32).toString('hex') })
  const jid = `mg-int-${operacao}@g.us`

  const semCredencial = await fetch(`http://127.0.0.1:${porta}/`, { method: 'POST' })
  assert.equal(semCredencial.status, 401)
  await semCredencial.body?.cancel()

  assert.deepEqual(await transporte.criar(execucaoId, operacao), { execucaoId, id: operacao })
  assert.deepEqual(await transporte.consultar(execucaoId, jid), { id: jid })
  assert.deepEqual(await transporte.alterar(execucaoId, operacao, 'remover'), { id: operacao, acao: 'remover' })
  await assert.rejects(estranho.criar(execucaoId, operacao), /401/)
  await assert.rejects(transporte.criar(randomUUID(), operacao), /404/)
  await assert.rejects(transporte.alterar(execucaoId, operacao, 'outra'), /404/)
  await assert.rejects(transporte.consultar(execucaoId, '123@g.us'), /404/)
  await assert.rejects(transporte.observar(execucaoId, operacao), { message: 'Transporte simulado recusado (HTTP 502).' })
})

test('expiração, revogação e rotação preservam o escopo e recusam resposta em trânsito', async t => {
  let instante = 1000
  const execucaoId = randomUUID()
  const titularId = randomUUID()
  const token = randomBytes(32).toString('hex')
  const credenciais = criarCredenciaisTransporte({ execucaoId, titularId, token, expiraEm: 2000, agora: () => instante })
  const iniciada = Promise.withResolvers()
  const finalizar = Promise.withResolvers()
  let efeitos = 0
  const autoridade = {
    async criar() {
      iniciada.resolve()
      await finalizar.promise
      efeitos++
      return { persistido: true }
    },
    observar: () => efeitos
  }
  const servidor = criarServidorWhatsAppSimulado({ autoridade, credenciais })
  servidor.listen(0, '127.0.0.1')
  await once(servidor, 'listening')
  t.after(() => {
    finalizar.resolve()
    servidor.closeAllConnections()
    servidor.close()
  })
  const porta = servidor.address().port
  const id = randomUUID()
  const anterior = criarTransporteWhatsAppSimulado({ porta, token })
  const pendente = assert.rejects(anterior.criar(execucaoId, id), /401/)
  await iniciada.promise
  credenciais.revogar()
  finalizar.resolve()
  await pendente
  await assert.rejects(anterior.observar(execucaoId, id), /401/)
  assert.throws(() => credenciais.rotacionar(token, 3000), /já utilizada/)
  const novo = randomBytes(32).toString('hex')
  credenciais.rotacionar(novo, 3000)
  assert.equal(credenciais.titularId, titularId)
  const atual = criarTransporteWhatsAppSimulado({ porta, token: novo })
  assert.equal(await atual.observar(execucaoId, id), 1)
  await assert.rejects(atual.observar(randomUUID(), id), /404/)
  instante = 3000
  await assert.rejects(atual.observar(execucaoId, id), /401/)
})
