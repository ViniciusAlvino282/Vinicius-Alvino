import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'

// Accept an existing disposable PostgreSQL client only. Never opens a connection.
export async function verificarContratosWorkers(client, { modo = 'candidato' } = {}) {
  if (!['base', 'candidato'].includes(modo)) throw new Error('Modo inválido')
  const sql = readFileSync(new URL('../admin/etapa15/preflight-contratos-workers.sql', import.meta.url), 'utf8')
  const { rows } = await client.query(sql)
  assert.equal(rows.length, 9, 'Inventário incompleto')
  assert.equal(new Set(rows.map(r => r.assinatura)).size, 9, 'Assinaturas duplicadas')
  const esperado = modo === 'base' ? 'AUSENTE' : 'OK'
  const divergencias = rows.filter(r => r.resultado !== esperado)
  assert.deepEqual(divergencias, [], 'Contratos incompatíveis: '+JSON.stringify(divergencias))
  return rows
}
