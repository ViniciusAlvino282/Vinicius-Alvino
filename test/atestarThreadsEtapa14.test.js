import assert from 'node:assert/strict'
import test from 'node:test'
import { atestarThreads } from '../database/admin/atestar-threads-etapa14.mjs'

const sids = ['S-1-5-21-1-2-3-1012', 'S-1-5-21-1-2-3-1013']
const direitos = ['THREAD_TERMINATE', 'THREAD_SUSPEND_RESUME', 'THREAD_GET_CONTEXT', 'THREAD_SET_CONTEXT',
  'THREAD_SET_INFORMATION', 'THREAD_SET_THREAD_TOKEN', 'WRITE_DAC', 'WRITE_OWNER']
const original = { estado: 'Inconclusivo', alvos: [{ pid: 9, problemas: ['Threads diferentes nas duas coletas'] }] }
const hora = segundo => `2026-11-28T07:00:0${segundo}.0000000Z`

function amostra() {
  const manifestos = sids.map((SID, i) => ({
    PID: 100 + i * 10, TID: 200 + i * 10, SID, CriadoUtc: hora(0), HerancaMarcador: 'Ausente',
    Filho: { PID: 101 + i * 10, CriadoUtc: hora(0) }
  }))
  const alvos = manifestos.flatMap(m => [
    { PID: m.PID, TID: m.TID, SID: m.SID, Pai: 90 },
    { PID: m.Filho.PID, TID: m.TID + 2, SID: m.SID, Pai: m.PID }
  ])
  return sids.map((Observador, i) => {
    const quadros = segundo => alvos.map(a => ({
      PID: a.PID, Pai: a.Pai, SID: a.SID === Observador ? a.SID : null,
      CriadoUtc: hora(0), UTC: hora(segundo),
      Threads: [a.TID, a.TID + 1].map(TID => ({ TID, Criacao: hora(1) })),
      CIM: a.SID === Observador ? [a.TID, a.TID + 1] : [a.TID]
    }))
    const Antes = quadros(2)
    const Resultados = Antes.flatMap(a => a.Threads.flatMap(thread => direitos.map(Direito => ({
      ...thread, PID: a.PID, Direito, Win32: a.SID === Observador ? 0 : 5
    }))))
    return { Ensaio: 'a'.repeat(32), Observador, Manifesto: manifestos[i],
      Antes, Depois: quadros(5), Inicio: hora(3), Fim: hora(4), Resultados }
  })
}

test('aprova cobertura integral com enumeração nativa estável mesmo se CIM omitir threads', () => {
  const resultado = atestarThreads(amostra(), sids, original)
  assert.equal(resultado.estado, 'Aprovado')
  assert.equal(resultado.negativas, 64)
  assert.equal(resultado.controles, 64)
  assert.equal(resultado.comparacaoCim.filter(item => item.soNativas.length).length, 8)
})

test('mantém inconclusivo quando thread termina ou um TID reaparece com outra criação', () => {
  for (const mudar of [
    threads => threads.pop(),
    threads => { threads[0].Criacao = hora(4) }
  ]) {
    const logs = amostra()
    mudar(logs[1].Depois[0].Threads)
    assert.equal(atestarThreads(logs, sids, original).estado, 'Inconclusivo')
  }
})

test('registros duplicados não compensam direitos ausentes', () => {
  const logs = amostra()
  logs[0].Resultados[0] = { ...logs[0].Resultados[1] }
  assert.equal(atestarThreads(logs, sids, original).estado, 'Inconclusivo')
})

test('reprova qualquer concessão cruzada', () => {
  const logs = amostra()
  logs[0].Resultados.find(linha => linha.Win32 === 5).Win32 = 0
  assert.equal(atestarThreads(logs, sids, original).estado, 'Reprovado')
})
