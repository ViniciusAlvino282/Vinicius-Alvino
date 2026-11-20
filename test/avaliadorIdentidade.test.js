import test from 'node:test'
import assert from 'node:assert/strict'
import { avaliarIdentidade, temPadraoNonoDigito, ESTADOS } from '../src/avaliadorIdentidade.js'

const pnSessao = '551101234567'
const pnAutorizado = '5511901234567'
const lidSessao = '111222333444555'
const consulta = { status: 'positiva_unica', pnRetornado: pnSessao, lidRetornado: lidSessao }
const base = { pnAutorizado, pnSessao, lidSessao, consulta }

for (const [nome, snapshot, estado, motivo] of [
  ['PN alternativo e LID consistente', base, ESTADOS.CONSISTENTE_NAO_AUTORIZADA, 'nono_digito_lid_coincidente'],
  ['PN retornado exato', { ...base, consulta: { ...consulta, pnRetornado: pnAutorizado } }, ESTADOS.CONSISTENTE_NAO_AUTORIZADA, 'nono_digito_lid_coincidente'],
  ['PN da sessao exato', { ...base, pnSessao: pnAutorizado, consulta: { status: 'timeout' } }, ESTADOS.CONFIRMADA, 'pn_sessao_exato'],
  ['PN da sessao divergente', { ...base, pnSessao: '551101234568' }, ESTADOS.DIVERGENTE, 'pn_sessao_divergente'],
  ['LID divergente', { ...base, consulta: { ...consulta, lidRetornado: '111222333444556' } }, ESTADOS.DIVERGENTE, 'lid_divergente'],
  ['PN retornado divergente', { ...base, consulta: { ...consulta, pnRetornado: '551101234568' } }, ESTADOS.INCONCLUSIVA, 'pn_consulta_nao_admissivel'],
  ['LID alfanumerico', { ...base, lidSessao: 'lid-sintetico' }, ESTADOS.INCONCLUSIVA, 'evidencia_incompleta'],
  ['sem consulta', { ...base, consulta: undefined }, ESTADOS.INCONCLUSIVA, 'evidencia_incompleta'],
  ['resposta multipla', { ...base, consulta: { ...consulta, status: 'multipla' } }, ESTADOS.INCONCLUSIVA, 'evidencia_incompleta'],
  ['resposta negativa', { ...base, consulta: { ...consulta, status: 'negativa' } }, ESTADOS.INCONCLUSIVA, 'evidencia_incompleta'],
  ['PN invalido', { ...base, pnAutorizado: 'invalido' }, ESTADOS.INCONCLUSIVA, 'pn_invalido'],
  ['timeout', { ...base, consulta: { status: 'timeout' } }, ESTADOS.INCONCLUSIVA, 'consulta_indisponivel'],
  ['socket obsoleto', { ...base, consulta: { ...consulta, status: 'obsoleta' } }, ESTADOS.INCONCLUSIVA, 'consulta_indisponivel']
]) {
  test(nome, () => {
    const resultado = avaliarIdentidade(snapshot)
    assert.deepEqual(resultado, { estado, motivo, autorizaWorkers: false })
    assert.ok(Object.isFrozen(resultado))
  })
}

test('regra compartilhada preserva o DDD valido e os oito digitos locais', () => {
  assert.equal(temPadraoNonoDigito(pnSessao, pnAutorizado), true)
  assert.equal(temPadraoNonoDigito('552301234567', '5523901234567'), false)
  assert.equal(temPadraoNonoDigito(pnSessao, '5511901234568'), false)
})
