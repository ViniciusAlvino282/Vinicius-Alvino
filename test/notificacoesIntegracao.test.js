import assert from 'node:assert/strict'
import { randomUUID } from 'node:crypto'
import test from 'node:test'
import { consumirNotificacoesSimuladas } from '../src/notificacoesIntegracao.js'

test('consumidor simulado usa RPCs restritas e não confirma sem retorno', async () => {
  const execucaoId = randomUUID()
  const workerId = randomUUID()
  const lote = Array.from({ length: 2 }, () => ({ notificacao_id: randomUUID(), lease_token: randomUUID() }))
  const chamadas = []
  const cliente = { async rpc(nome, params) {
    assert.equal(params.p_execucao_id, execucaoId)
    chamadas.push([nome, params.p_fase])
    if (nome === 'verificar_execucao_integracao') return { data: true }
    assert.equal(params.p_worker_id, workerId)
    if (nome === 'reivindicar_notificacoes_integracao') return { data: lote }
    const segunda = params.p_notificacao_id === lote[1].notificacao_id
    assert.equal(params.p_lease_token, lote[Number(segunda)].lease_token)
    return { data: !segunda || params.p_fase !== 'retorno' }
  } }
  assert.deepEqual(await consumirNotificacoesSimuladas({ cliente, execucaoId, workerId }), {
    enviadas: 1, interrompidas: 1
  })
  assert.deepEqual(chamadas.slice(0, 2).map(([nome]) => nome), [
    'verificar_execucao_integracao', 'reivindicar_notificacoes_integracao'
  ])
  assert.deepEqual(chamadas.slice(2).map(([, fase]) => fase), ['iniciar','retorno','confirmar','iniciar','retorno'])
})
