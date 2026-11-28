import { createHash } from 'node:crypto'

export function hashPnMutacao(jid) {
  return createHash('sha256').update(jid).digest('hex')
}

export async function transicionarMutacao(rpc, op, workerId, fase, jid = null) {
  return await rpc('transicionar_mutacao_whatsapp', {
    p_operacao_id: op.operacao_id,
    p_worker_id: workerId,
    p_lease_token: op.lease_token,
    p_fase: fase,
    p_jid: jid
  }) === true
}
