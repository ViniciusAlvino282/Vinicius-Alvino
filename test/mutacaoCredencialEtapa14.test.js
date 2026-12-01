import assert from 'node:assert/strict'
import { randomBytes, randomUUID } from 'node:crypto'
import { once } from 'node:events'
import { test } from 'node:test'
import { criarCredenciaisTransporte, criarServidorWhatsAppSimulado, criarTransporteWhatsAppSimulado } from '../src/transporteWhatsAppSimulado.js'

for (const cenario of ['expirado antes', 'expirado durante', 'revogado durante']) {
  test('Etapa 14: bearer ' + cenario + ' e observacao sem repetir mutacao', async () => {
    let agora = 1000
    let efeitos = 0
    const execucaoId = randomUUID()
    const titularId = randomUUID()
    const operacaoId = randomUUID()
    const token = randomBytes(32).toString('hex')
    const credenciais = criarCredenciaisTransporte({ execucaoId, titularId, token, expiraEm: 2000, agora: () => agora })
    const autoridade = {
      async alterar(execucao, operacao, acao) {
        assert.deepEqual([execucao, operacao, acao], [execucaoId, operacaoId, 'adicionar'])
        efeitos++
        if (cenario === 'expirado durante') agora = 2000
        if (cenario === 'revogado durante') credenciais.revogar()
        return { presente: true }
      },
      async observar(execucao, operacao) {
        assert.deepEqual([execucao, operacao], [execucaoId, operacaoId])
        return { presente: efeitos > 0 }
      }
    }
    const servidor = criarServidorWhatsAppSimulado({ autoridade, credenciais })
    servidor.listen(0, '127.0.0.1')
    await once(servidor, 'listening')
    try {
      const porta = servidor.address().port
      const transporte = criarTransporteWhatsAppSimulado({ porta, token })
      if (cenario === 'expirado antes') agora = 2000
      await assert.rejects(transporte.alterar(execucaoId, operacaoId, 'adicionar'), /HTTP 401/)
      const esperado = cenario === 'expirado antes' ? 0 : 1
      assert.equal(efeitos, esperado)
      const novoToken = randomBytes(32).toString('hex')
      credenciais.rotacionar(novoToken, agora + 1000)
      const novo = criarTransporteWhatsAppSimulado({ porta, token: novoToken })
      for (let i = 0; i < 2; i++) {
        assert.deepEqual(await novo.observar(execucaoId, operacaoId), { presente: esperado === 1 })
        assert.equal(efeitos, esperado)
      }
    } finally {
      servidor.closeAllConnections()
      await new Promise((resolve, reject) => servidor.close(err => err ? reject(err) : resolve()))
    }
  })
}
