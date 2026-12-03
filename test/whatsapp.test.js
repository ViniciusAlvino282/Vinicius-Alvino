import assert from 'node:assert/strict'
import { EventEmitter } from 'node:events'
import test from 'node:test'
import { createWhatsApp } from '../src/whatsapp.js'
import { normalizarJid, normalizarTelefone } from '../src/baileysGrupos.js'

const telefone = '491760000000'
const jid = telefone + '@s.whatsapp.net'

function fixture({ antesDaSessao = async () => {}, criarSocket } = {}) {
  let sockets = 0
  let liberacoes = 0
  let sessaoIniciada
  const iniciada = new Promise(resolve => { sessaoIniciada = resolve })
  const socket = { user: { id: jid }, ev: new EventEmitter(), end() {} }
  const wa = createWhatsApp({
    contaAutorizada: telefone,
    async bloquear() { return async () => { liberacoes++ } },
    async carregar() {
      return {
        motivos: { restartRequired: 515, loggedOut: 401 },
        async carregarSessao() {
          sessaoIniciada()
          await antesDaSessao()
          return { state: { creds: { registered: true, me: { id: jid } } }, async saveCreds() {} }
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
