import assert from 'node:assert/strict'
import { EventEmitter } from 'node:events'
import test from 'node:test'
import { createWhatsApp } from '../src/whatsapp.js'
import { normalizarJid, normalizarTelefone } from '../src/baileysGrupos.js'

const telefone = '491760000000'
const jid = telefone + '@s.whatsapp.net'

function fixture({ antesDaSessao = async () => {}, criarSocket, contaAutorizada = telefone, jidPersistido = jid } = {}) {
  let sockets = 0
  let liberacoes = 0
  let sessaoIniciada
  const iniciada = new Promise(resolve => { sessaoIniciada = resolve })
  const socket = { user: { id: jid }, ev: new EventEmitter(), end() {} }
  const wa = createWhatsApp({
    contaAutorizada,
    async bloquear() { return async () => { liberacoes++ } },
    async carregar() {
      return {
        motivos: { restartRequired: 515, loggedOut: 401 },
        async carregarSessao() {
          sessaoIniciada()
          await antesDaSessao()
          return { state: { creds: { registered: true, me: { id: jidPersistido } } }, async saveCreds() {} }
        },
        criarSocket(opcoes) { sockets++; return criarSocket ? criarSocket(opcoes) : socket }
      }
    }
  })
  return { wa, socket, iniciada, sockets: () => sockets, liberacoes: () => liberacoes }
}

test('stop durante inicializacao impede socket e libera a sessao', async () => {
  let continuar
  const bloqueio = new Promise(resolve => { continuar = resolve })
  const { wa, iniciada, sockets, liberacoes } = fixture({ antesDaSessao: () => bloqueio })
  wa.start()
  await iniciada
  const pendente = assert.rejects(wa.waitOpen(), /encerrada/)
  const encerramento = wa.stop()
  continuar()
  await Promise.all([encerramento, pendente])
  assert.equal(sockets(), 0)
  assert.equal(liberacoes(), 1)
})

test('start idempotente, timeout e cancelamento de reconexao', async () => {
  const { wa, socket, iniciada, sockets } = fixture()
  wa.start()
  wa.start()
  await iniciada
  await assert.rejects(wa.waitOpen(5), /Tempo esgotado/)
  const abertura = wa.waitOpen()
  socket.ev.emit('connection.update', { connection: 'open' })
  await abertura
  socket.ev.emit('connection.update', { connection: 'close', lastDisconnect: { error: { output: { statusCode: 515 } } } })
  await wa.stop()
  await new Promise(resolve => setTimeout(resolve, 10))
  assert.equal(sockets(), 1)
})

test('normalizacao preserva DDI e nono digito e distingue PN de LID', () => {
  assert.equal(normalizarTelefone('+49 (176) 000-0000'), telefone)
  assert.equal(normalizarTelefone('+55 (81) 9999-0000'), '558199990000')
  assert.equal(normalizarTelefone('+55 (81) 99999-0000'), '5581999990000')
  assert.equal(normalizarTelefone('491760000000@lid'), null)
  assert.equal(normalizarJid('491760000000@exemplo.com'), null)
})

test('valida o PN do socket com sufixo de dispositivo e rejeita PN divergente ou LID isolado', async t => {
  for (const [id, autorizado] of [
    [`${telefone}:24@s.whatsapp.net`, true],
    ['491760000001:24@s.whatsapp.net', false],
    [`${telefone}:24@lid`, false]
  ]) {
    const socketPronto = Promise.withResolvers()
    const { wa } = fixture({
      contaAutorizada: '+49 (176) 000-0000',
      criarSocket() {
        const socket = { user: { id, lid: `${telefone}:24@lid` }, ev: new EventEmitter(), end() {} }
        socketPronto.resolve(socket)
        return socket
      }
    })
    t.after(() => wa.stop())
    wa.start()
    const socket = await socketPronto.promise
    socket.ev.emit('connection.update', { connection: 'open' })
    if (autorizado) await wa.waitOpen(1000)
    else await assert.rejects(wa.waitOpen(1000), /Conta conectada diverge/)
    assert.equal(wa.isOpen(), autorizado)
  }
})

test('socket reconecta sem replay e ignora eventos tardios do socket anterior', async t => {
  const aguardandoSockets = [Promise.withResolvers(), Promise.withResolvers()]
  let total = 0
  let envios = 0
  const { wa } = fixture({
    criarSocket(opcoes) {
      const socket = { user: { id: jid }, ev: new EventEmitter(), sendMessage() { envios++ }, end() {} }
      aguardandoSockets[total++].resolve({ socket, opcoes })
      return socket
    }
  })
  t.after(() => wa.stop())
  wa.start()
  const primeira = await aguardandoSockets[0].promise
  await assert.rejects(wa.waitOpen(5), /Tempo esgotado/)
  primeira.socket.ev.emit('connection.update', { connection: 'open' })
  await wa.waitOpen(1000)
  primeira.socket.ev.emit('connection.update', { connection: 'close', lastDisconnect: { error: { output: { statusCode: 515 } } } })
  assert.equal(wa.isOpen(), false)
  const nova = await aguardandoSockets[1].promise
  primeira.socket.ev.emit('connection.update', { connection: 'open' })
  assert.equal(wa.isOpen(), false)

  const key = { id: 'FIXTURE01', remoteJid: jid, fromMe: true }
  nova.socket.ev.emit('connection.update', { connection: 'open' })
  await wa.waitOpen(1000)
  for (const status of [4, 2, 3, 3]) nova.socket.ev.emit('messages.update', [{ key, update: { status } }])
  nova.socket.ev.emit('message-receipt.update', [{ key, receipt: { userJid: jid, readTimestamp: 1 } }])
  assert.equal(await nova.opcoes.getMessage(key), undefined)
  assert.equal(wa.socket(), nova.socket)
  assert.equal(envios, 0)
})

test('nono digito exige confirmacao do WhatsApp para o PN brasileiro persistido', async t => {
  const contaAutorizada = '5581999990000'
  const pn = '558199990000:24@s.whatsapp.net'
  const lid = '123456789012345@lid'
  for (const [nome, resposta, permitido] of [
    ['PN retornado', [{ exists: true, jid: pn }], true],
    ['LID confirmado', [{ exists: true, jid: contaAutorizada + '@s.whatsapp.net', lid }], true],
    ['LID de outra conta', [{ exists: true, jid: contaAutorizada + '@s.whatsapp.net', lid: '123456789012346@lid' }], false],
    ['PN de outro DDD', [{ exists: true, jid: '558299990000@s.whatsapp.net', lid }], false],
    ['sem resultado', [], false],
    ['falha da consulta', null, false]
  ]) {
    await t.test(nome, async t => {
      const pronto = Promise.withResolvers()
      const { wa } = fixture({
        contaAutorizada, jidPersistido: pn,
        criarSocket() {
          const socket = {
            user: { id: pn, lid: lid.replace('@', ':24@') }, ev: new EventEmitter(), end() {},
            async onWhatsApp(numero) {
              assert.equal(numero, contaAutorizada)
              assert.equal(wa.isOpen(), false)
              if (!resposta) throw new Error('Consulta indisponivel')
              return resposta
            }
          }
          pronto.resolve(socket)
          return socket
        }
      })
      t.after(() => wa.stop())
      wa.start()
      const socket = await pronto.promise
      socket.ev.emit('connection.update', { connection: 'open' })
      if (permitido) await wa.waitOpen(1000)
      else await assert.rejects(wa.waitOpen(1000), /Conta conectada diverge/)
    })
  }
  for (const jidPersistido of ['558299990000@s.whatsapp.net', '548199990000@s.whatsapp.net']) {
    const { wa, sockets } = fixture({ contaAutorizada, jidPersistido })
    wa.start()
    await assert.rejects(wa.waitOpen(1000), /Falha ao inicializar/)
    assert.equal(sockets(), 0)
    await wa.stop()
  }
})
