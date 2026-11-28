import assert from 'node:assert/strict'
import test from 'node:test'
import { consolidar } from '../database/admin/atestar-isolamento-processos-etapa14.mjs'

const sids = ['S-1-5-21-1-2-3-1012', 'S-1-5-21-1-2-3-1013']
const processo = ['PROCESS_VM_READ', 'PROCESS_VM_WRITE', 'PROCESS_VM_OPERATION', 'PROCESS_DUP_HANDLE',
  'PROCESS_TERMINATE', 'WRITE_DAC', 'WRITE_OWNER']
const thread = ['THREAD_TERMINATE', 'THREAD_SUSPEND_RESUME', 'THREAD_GET_CONTEXT', 'THREAD_SET_CONTEXT',
  'THREAD_SET_INFORMATION', 'THREAD_SET_THREAD_TOKEN', 'WRITE_DAC', 'WRITE_OWNER']

function amostra() {
  return sids.map(observador => sids.flatMap((sid, indice) => [0, 1].map(filho => {
    const PID = 100 + 10 * indice + filho
    const tempo = Date.UTC(2026, 10, 28, 12, 0, filho)
    const ControleProprio = observador === sid
    const Win32 = ControleProprio ? 0 : 5
    const aces = { Proprietario: sid, ACEs: `AccessAllowed|${sid}|0x001FFFFF|None; AccessAllowed|S-1-5-18|0x001FFFFF|None` }
    const Registros = [
      { Tipo: 'TokenObservador', SID: observador },
      { Tipo: 'Alvo', PID, Nome: 'node.exe', Pai: filho ? PID - 1 : 42,
        Criado: `/Date(${tempo})/`, SIDToken: ControleProprio ? sid : null },
      ...processo.map(Direito => ({ Tipo: 'Handle', PID, Direito, Win32 }))
    ]
    if (ControleProprio) Registros.push({ Tipo: 'Descritor', PID, ...aces })
    for (let i = 0; i < 8 + indice; i++) {
      const TID = PID * 10 + i
      Registros.push(...thread.map(Direito => ({ Tipo: 'Thread', PID, TID, Direito, Win32 })))
      if (ControleProprio) Registros.push({ Tipo: 'DescritorThread', PID, TID, ...aces })
    }
    return { Estado: ControleProprio ? 'Aprovado' : 'Inconclusivo', ControleProprio, Observador: observador,
      PID, CriadoUtc: new Date(tempo).toISOString(), SIDEsperado: sid, Registros }
  })))
}

const resumir = logs => consolidar(...logs.map(log => log.map(linha => JSON.stringify(linha)).join('\n')), ...sids)

test('correlaciona controles próprios sem exigir acesso cruzado ao token', () => {
  const resultado = resumir(amostra())
  assert.equal(resultado.estado, 'Aprovado')
  assert.equal(resultado.negativas, 300)
  assert.equal(resultado.controlesPositivos, 300)
  assert.equal(resultado.concessoes, 0)
})

test('reprova concessão cruzada em thread posterior', () => {
  const logs = amostra()
  logs[0].find(linha => !linha.ControleProprio).Registros
    .find(registro => registro.Direito === 'THREAD_GET_CONTEXT').Win32 = 0
  assert.equal(resumir(logs).estado, 'Reprovado')
})

test('distingue uma thread sem cobertura cruzada de uma concessão indevida', () => {
  const logs = amostra()
  const alvo = logs[0].find(linha => !linha.ControleProprio)
  const tid = alvo.Registros.find(registro => registro.Tipo === 'Thread').TID
  alvo.Registros = alvo.Registros.filter(registro => registro.TID !== tid)
  const resultado = resumir(logs)
  assert.equal(resultado.estado, 'Inconclusivo')
  assert.equal(resultado.concessoes, 0)
  assert.equal(resultado.negativas, 292)
  assert.deepEqual(resultado.alvos.find(item => item.pid === alvo.PID).threadsSoProprias, [tid])
})

test('mantém inconclusivo com direito duplicado, pai divergente ou descritor faltante', () => {
  const alteracoes = [
    registros => { registros.find(item => item.Direito === 'PROCESS_VM_READ').Direito = 'PROCESS_VM_WRITE' },
    registros => { registros.find(item => item.Tipo === 'Alvo').Pai++ },
    registros => { registros.splice(registros.findIndex(item => item.Tipo === 'DescritorThread'), 1) }
  ]
  for (const [indice, alterar] of alteracoes.entries()) {
    const logs = amostra()
    const alvo = logs[0].find(linha => linha.ControleProprio === (indice === 2))
    alterar(alvo.Registros)
    assert.equal(resumir(logs).estado, 'Inconclusivo')
  }
})
