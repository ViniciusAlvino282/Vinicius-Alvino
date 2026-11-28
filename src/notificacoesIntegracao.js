import { randomUUID } from 'node:crypto'
import { comClienteIntegracao } from './controleIntegracao.js'

const uuid = /^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/i

export async function consumirNotificacoesSimuladas({ cliente, execucaoId, limite = 10, workerId = randomUUID() }) {
  if (!uuid.test(execucaoId ?? '') || !uuid.test(workerId ?? '') ||
      !Number.isInteger(limite) || limite < 1 || limite > 50) {
    throw new Error('Parâmetros de notificações simuladas inválidos.')
  }

  async function rpc(nome, parametros = {}) {
    const { data, error } = await cliente.rpc(nome, { ...parametros, p_execucao_id: execucaoId })
    if (error) throw new Error('RPC de notificação simulada recusada.')
    return data
  }

  if (await rpc('verificar_execucao_integracao') !== true) throw new Error('Execução indisponível.')
  const lote = await rpc('reivindicar_notificacoes_integracao', { p_worker_id: workerId, p_limite: limite })
  let enviadas = 0
  let interrompidas = 0
  for (const item of lote) {
    const referencia = { p_worker_id: workerId, p_notificacao_id: item.notificacao_id, p_lease_token: item.lease_token }
    const transicionar = fase => rpc('transicionar_notificacao_integracao', { ...referencia, p_fase: fase })
    if (await transicionar('iniciar') && await transicionar('retorno') && await transicionar('confirmar')) {
      enviadas++
    } else {
      interrompidas++
    }
  }
  return { enviadas, interrompidas }
}

export function executarNotificacoesIntegracao({ ambiente, execucaoId, limite }, carregarCliente) {
  return comClienteIntegracao(ambiente, cliente =>
    consumirNotificacoesSimuladas({ cliente, execucaoId, limite }), carregarCliente)
}
