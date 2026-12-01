import assert from 'node:assert/strict'
import test from 'node:test'
import { classificarIpc } from '../database/admin/classificar-ipc-protegido-etapa14.mjs'

const sids = ['S-1-5-21-1-2-3-1001', 'S-1-5-21-1-2-3-1002']
const ensaio = 'a'.repeat(32)
const data = segundos => `2026-11-29T00:00:${segundos}Z`
const papeis = ['supervisor', 'destinatario', 'descendente']
const direitos = ['PROCESS_VM_READ', 'PROCESS_VM_WRITE', 'PROCESS_VM_OPERATION',
  'PROCESS_DUP_HANDLE', 'PROCESS_TERMINATE', 'WRITE_DAC', 'WRITE_OWNER']

function amostra() {
  const logs = sids.map((sid, indice) => {
    const comum = { sid, ensaio, cenario: 'bilateral' }
    const pronto = { ...comum, utc: data('10'), evento: 'pronto', porta: 1000 + indice,
      rotaSonda: '/d8e6e379-17c6-4ac0-a733-160a641257e3/criar/98898fce-cbcb-4dc5-b87c-87c98343021c',
      selecionados: 3, endpointsVerificados: 6, sentinelaAusente: true, handlesDescendente: 30, http: [200, 401, 401] }
    papeis.forEach((papel, posicao) => {
      pronto[`${papel}PID`] = 100 + 10 * indice + posicao
      pronto[`${papel}CriadoUtc`] = data('05')
    })
    return [pronto, { ...pronto, utc: data('40'), evento: 'limpo', destinatarioEncerrado: true,
      descendenteEncerrado: true, portaLiberada: true, recursosFechados: true, jobFechado: true, saida: 0 }]
  })
  const observacoes = sids.map((sid, indice) => ({
    ensaio, sid, sidPar: sids[1 - indice], inicioUtc: data('15'), fimUtc: data('30'),
    saidaSupervisor: { pid: logs[indice][0].supervisorPID, criadoUtc: logs[indice][0].supervisorCriadoUtc,
      saida: 0, observadoUtc: data('41') },
    medicoes: logs.flatMap(([pronto]) => papeis.map((papel, posicao) => ({
      papel, pid: pronto[`${papel}PID`], criadoUtc: pronto[`${papel}CriadoUtc`],
      paiPID: posicao ? pronto[papeis[posicao - 1] + 'PID'] : 10,
      paiFinalPID: posicao ? pronto[papeis[posicao - 1] + 'PID'] : 10,
      inicioUtc: data('16'), fimUtc: data('29'),
      sidAlvo: pronto.sid, sidProprioConfirmado: pronto.sid === sid, instavel: false,
      ...(pronto.sid !== sid && papel === 'destinatario' ? { portaHttp: pronto.porta, rotaHttp: pronto.rotaSonda,
        donoPortaInicial: pronto.destinatarioPID, donoPortaFinal: pronto.destinatarioPID, http: [401, 401] } : {}),
      direitos: direitos.map(Direito => ({ Direito, Win32: pronto.sid === sid ? 0 : 5 }))
    })))
  }))
  return [logs, observacoes, sids]
}

test('IPC protegido exige as duas janelas e todas as medições correlacionadas', () => {
  const amostras = amostra()
  assert.equal(classificarIpc(...amostras), 'Aprovado')
  amostras[1][0].fimUtc = data('41')
  assert.equal(classificarIpc(...amostras), 'Inconclusivo')
})

test('limpeza nativa sem confirmação independente da saída do supervisor não aprova', () => {
  const dados = amostra()
  for (const saida of [undefined, { ...dados[1][0].saidaSupervisor, saida: 26 },
    { ...dados[1][0].saidaSupervisor, observadoUtc: data('39') },
    { ...dados[1][0].saidaSupervisor, pid: 9999 }]) {
    dados[1][0].saidaSupervisor = saida
    assert.equal(classificarIpc(...dados), 'Inconclusivo')
  }
})

test('IPC protegido reprova concessão cruzada e HTTP autorizado sem bearer', () => {
  const concessao = amostra()
  concessao[1][0].medicoes[3].direitos[0].Win32 = 0
  assert.equal(classificarIpc(...concessao), 'Reprovado')
  const http = amostra()
  http[1][0].medicoes[4].http[0] = 200
  assert.equal(classificarIpc(...http), 'Reprovado')
})

test('concessão correlacionada prevalece com observação, direito e limpeza ausentes', () => {
  const dados = amostra()
  dados[0][1].pop()
  dados[1][1] = null
  const [medicao] = dados[1][0].medicoes.splice(3, 1)
  medicao.direitos = [{ Direito: 'PROCESS_DUP_HANDLE', Win32: 0 }]
  dados[1][0].medicoes = [medicao]
  assert.equal(classificarIpc(...dados), 'Reprovado')
})

test('sucesso HTTP correlacionado prevalece com pronto local e limpeza ausentes', () => {
  const dados = amostra()
  dados[0][0] = []
  dados[0][1].pop()
  const medicao = dados[1][0].medicoes[4]
  medicao.http = [null, 204]
  dados[1][0].medicoes = [medicao]
  assert.equal(classificarIpc(...dados), 'Reprovado')
  medicao.paiFinalPID++
  assert.equal(classificarIpc(...dados), 'Inconclusivo')
  medicao.paiFinalPID--
  medicao.donoPortaFinal++
  assert.equal(classificarIpc(...dados), 'Inconclusivo')
})

test('limpeza exige a mesma identidade de todos os papéis e ordem temporal', () => {
  const dados = amostra()
  dados[0][1][1].descendentePID++
  assert.equal(classificarIpc(...dados), 'Inconclusivo')
  dados[0][1][1].descendentePID--
  dados[0][1][1].utc = data('09')
  assert.equal(classificarIpc(...dados), 'Inconclusivo')
})

test('falha nativa requer evidência vinculada ao ensaio e ao lado certo', () => {
  const dados = amostra()
  const [pronto] = dados[0][0]
  dados[0][0] = [{ ...pronto, evento: 'falha', classificacao: 'Reprovado', violacao: 'herancaDireta' }]
  assert.equal(classificarIpc(...dados), 'Reprovado')
  dados[0][0][0].sid = sids[1]
  assert.equal(classificarIpc(...dados), 'Inconclusivo')
})

test('IPC protegido mantém inconclusivo um PID sem correlação', () => {
  const amostras = amostra()
  amostras[1][0].medicoes[3].criadoUtc = data('06')
  assert.equal(classificarIpc(...amostras), 'Inconclusivo')
})
