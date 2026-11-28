import test from 'node:test'
import assert from 'node:assert/strict'
import { EventEmitter } from 'node:events'
import { resolve } from 'node:path'
import { diagnosticarPresenca } from '../src/diagnosticoPresencaGrupo.js'

const config = {
  grupo: '120363000000001111@g.us',
  aluno: '11111111-1111-4111-8111-111111111111',
  operacao: '22222222-2222-4222-8222-222222222222',
  telefone: '5581900000101',
  pasta: resolve('sessao-sintetica'),
  autorizado: true
}
const pn = config.telefone + '@s.whatsapp.net'
const lid = '123456789123456@lid'
const outro = '123456789123457@lid'
const segredo = 'token-sintetico'
const creds = { me: { id: outro }, segredo }

function fixture({
  participantes = [{ id: outro }], modo = 'lid', eventos = [{ connection: 'open' }],
  size = participantes.length, metadataError, semLogin, link, falhaSalvar, consultaPendente,
  falhaSocket
} = {}) {
  const chamadas = []
  const ev = new EventEmitter()
  const estado = { carregamentos: 0, sockets: 0, finais: 0, escritas: 0 }
  const deps = {
    timeoutMs: 100,
    canonico: async path => path,
    stat: async path => ({
      isDirectory: () => path === config.pasta,
      isFile: () => path !== config.pasta,
      isSymbolicLink: () => Boolean(link),
      nlink: 1
    }),
    async carregarSessao() {
      estado.carregamentos++
      return {
        state: { creds: semLogin ? {} : creds },
        async saveCreds() {
          estado.escritas++
          if (falhaSalvar) throw Error(segredo)
        }
      }
    },
    criarSocket() {
      estado.sockets++
      if (falhaSocket) throw Error(segredo)
      queueMicrotask(() => {
        for (const evento of eventos) ev.emit('connection.update', evento)
      })
      return {
        ev, user: { id: outro },
        async groupMetadata(jid) {
          chamadas.push('metadados')
          assert.equal(jid, config.grupo)
          if (metadataError) throw metadataError
          return { id: jid, addressingMode: modo, size, participants: participantes }
        },
        async onWhatsApp(telefone) {
          chamadas.push('resolucao')
          assert.equal(telefone, config.telefone)
          if (consultaPendente) return consultaPendente(ev)
          return [{ exists: true, jid: pn, lid }]
        },
        end() {
          estado.finais++
          if (falhaSalvar) ev.emit('creds.update')
        }
      }
    }
  }
  return { deps, chamadas, estado, ev }
}

for (const [label, options, presenca, motivo] of [
  ['LID presente', { participantes: [{ id: lid, jid: pn }] }, 'presente', 'identificador_confirmado_no_modo_do_grupo'],
  ['PN presente', { modo: 'pn', participantes: [{ id: pn }] }, 'presente', 'identificador_confirmado_no_modo_do_grupo'],
  ['LID ausente com lista comparavel', {}, 'ausente', 'sem_correspondencia_na_lista_comparavel'],
  ['PN ausente com lista comparavel', { modo: 'pn', participantes: [{ id: '5581900000102@s.whatsapp.net' }] }, 'ausente', 'sem_correspondencia_na_lista_comparavel'],
  ['lista duplicada', { participantes: [{ id: outro }, { id: outro }] }, 'inconclusiva', 'evidencia_insuficiente'],
  ['lista parcial', { size: 2 }, 'inconclusiva', 'evidencia_insuficiente'],
  ['lista sem identificador do modo', { participantes: [{ jid: '5581900000102@s.whatsapp.net' }] }, 'inconclusiva', 'evidencia_insuficiente'],
  ['PN sem LID correspondente', { participantes: [{ id: outro, jid: pn }] }, 'inconclusiva', 'evidencia_insuficiente'],
  ['identificacao ambigua', { participantes: [{ id: lid }, { id: lid }] }, 'inconclusiva', 'identificacao_ambigua_ou_conflitante'],
  ['erro da consulta', { metadataError: Error(segredo) }, 'inconclusiva', 'falha_comunicacao'],
  ['QR inesperado', { eventos: [{ qr: segredo }, { connection: 'open' }] }, 'inconclusiva', 'novo_pareamento_solicitado'],
  ['fechamento antes da abertura', { eventos: [{ connection: 'close' }] }, 'inconclusiva', 'falha_conexao'],
  ['falha ao criar socket', { falhaSocket: true }, 'inconclusiva', 'falha_conexao'],
  ['sem login local', { semLogin: true }, 'inconclusiva', 'sessao_nao_reutilizavel'],
  ['sessao vinculada por link', { link: true }, 'inconclusiva', 'sessao_nao_reutilizavel'],
  ['falha ao persistir credenciais durante encerramento', { falhaSalvar: true }, 'inconclusiva', 'falha_persistencia']
]) {
  test(label, async () => {
    const { deps, chamadas, estado } = fixture(options)
    const resultado = await diagnosticarPresenca(config, deps)
    assert.equal(resultado.presenca, presenca)
    assert.equal(resultado.motivo, motivo)
    assert.equal(resultado.consulta_conclusiva, presenca !== 'inconclusiva')
    assert.equal(resultado.membro_encontrado, presenca === 'inconclusiva' ? null : presenca === 'presente')
    assert.equal(resultado.operacao_id, config.operacao)
    if (presenca !== 'inconclusiva') assert.equal(resultado.addressingMode, options.modo ?? 'lid')
    for (const valor of [config.telefone, pn, lid, outro, segredo]) {
      assert.ok(!JSON.stringify(resultado).includes(valor))
    }
    if (options.eventos || options.semLogin || options.link || options.falhaSocket) assert.deepEqual(chamadas, [])
    if (options.semLogin || options.link) assert.equal(estado.sockets, 0)
  })
}

for (const [caso, alteracao, campos] of [
  ['consentimento ausente', { autorizado: false }, ['WA_DIAGNOSTICO_AUTORIZO_LEITURA']],
  ['telefone com dominio incorreto', { telefone: config.telefone + '@lid' }, ['WA_DIAGNOSTICO_TELEFONE']],
  ['telefone ausente', { telefone: undefined }, ['WA_DIAGNOSTICO_TELEFONE']],
  ['pasta relativa', { pasta: 'sessao-privada' }, ['WA_AUTH_DIR']],
  ['grupo invalido', { grupo: pn }, ['WA_DIAGNOSTICO_GRUPO_ID']],
  ['varios campos invalidos', { telefone: 'curto', pasta: undefined }, ['WA_DIAGNOSTICO_TELEFONE', 'WA_AUTH_DIR']]
]) {
  test(caso + ' identifica campos sem carregar a sessao', async () => {
    const { deps, estado, chamadas } = fixture()
    deps.stat = () => assert.fail('A configuração inválida não pode acessar a sessão')
    const resultado = await diagnosticarPresenca({ ...config, ...alteracao }, deps)
    assert.equal(resultado.presenca, 'inconclusiva')
    assert.equal(resultado.motivo, 'configuracao_invalida')
    assert.equal(resultado.addressingMode, 'desconhecido')
    assert.equal(resultado.consulta_conclusiva, false)
    assert.deepEqual(resultado.campos_invalidos, campos)
    assert.equal(estado.carregamentos, 0)
    assert.equal(estado.sockets, 0)
    assert.deepEqual(chamadas, [])
    assert.doesNotMatch(JSON.stringify(resultado), /sessao-privada|curto|5581900000101/)
  })
}

test('tempo limite encerra socket mesmo sem abertura', async () => {
  const { deps, estado } = fixture({ eventos: [] })
  const resultado = await diagnosticarPresenca(config, { ...deps, timeoutMs: 5 })
  assert.equal(resultado.motivo, 'tempo_limite')
  assert.equal(estado.finais, 1)
})

test('desconexao invalida a consulta e absorve rejeicao tardia', async () => {
  let rejeitar
  const { deps, estado } = fixture({
    consultaPendente(ev) {
      queueMicrotask(() => ev.emit('connection.update', { connection: 'close' }))
      return new Promise((_, reject) => { rejeitar = reject })
    }
  })
  const resultado = await diagnosticarPresenca(config, deps)
  rejeitar(Error(segredo))
  await new Promise(setImmediate)
  assert.equal(resultado.motivo, 'conexao_perdida')
  assert.equal(resultado.addressingMode, 'lid')
  assert.equal(estado.finais, 1)
})

const rejeicaoSegura = () => Object.assign(Error(segredo), { isBoom: true, data: 403 })
for (const [label, options, etapa, motivo, detalhe, codigo] of [
  ['metadados falham', { metadataError: rejeicaoSegura() }, 'consulta_metadados', 'falha_comunicacao', undefined, 403],
  ['metadados sem lista', { participantes: null, size: 0 }, 'consulta_metadados', 'metadados_invalidos'],
  ['modo desconhecido', { modo: segredo }, 'modo_enderecamento', 'modo_nao_suportado'],
  ['onWhatsApp rejeita', { consultaPendente: () => { throw rejeicaoSegura() } }, 'resolucao_pn_lid', 'falha_comunicacao', undefined, 403],
  ['onWhatsApp sem resposta', { consultaPendente: () => undefined }, 'resolucao_pn_lid', 'identidade_nao_resolvida', 'resposta_resolucao_invalida'],
  ['onWhatsApp vazio', { consultaPendente: () => [] }, 'resolucao_pn_lid', 'identidade_nao_resolvida', 'nenhum_contato_retornado'],
  ['onWhatsApp devolve PN diferente', { consultaPendente: () => [{ exists: true, jid: '5581900000199@s.whatsapp.net', lid }] }, 'resolucao_pn_lid', 'identidade_nao_resolvida', 'nenhum_pn_correspondente'],
  ['contatos correspondentes multiplos', { consultaPendente: () => [{ exists: true, jid: pn, lid }, { exists: true, jid: pn, lid: outro }] }, 'resolucao_pn_lid', 'identidade_nao_resolvida', 'multiplos_contatos_correspondentes'],
  ['PN valido sem LID', { consultaPendente: () => [{ exists: true, jid: pn }] }, 'resolucao_pn_lid', 'identidade_nao_resolvida', 'lid_ausente_ou_invalido'],
  ['comparacao com registro invalido', { participantes: [null] }, 'comparacao_participantes', 'falha_comparacao'],
  ['comparacao ambigua', { participantes: [{ id: lid }, { id: lid }] }, 'classificacao_presenca', 'identificacao_ambigua_ou_conflitante'],
  ['ausencia comparavel', {}, 'classificacao_presenca', 'sem_correspondencia_na_lista_comparavel']
]) {
  test(label + ' registra etapa e evidencia sanitizada', async () => {
    const { deps, chamadas } = fixture(options)
    const resultado = await diagnosticarPresenca(config, deps)
    assert.equal(resultado.etapa, etapa)
    assert.equal(resultado.motivo, motivo)
    assert.equal(resultado.detalhe_resolucao, detalhe)
    assert.equal(resultado.codigo_whatsapp, codigo ?? null)
    assert.equal(resultado.membro_encontrado, label === 'ausencia comparavel' ? false : null)
    if (['consulta_metadados', 'modo_enderecamento'].includes(etapa)) {
      assert.deepEqual(chamadas, ['metadados'])
    }
    const json = JSON.stringify(resultado)
    for (const valor of [segredo, pn, lid, outro, '5581900000199']) assert.ok(!json.includes(valor))
  })
}
