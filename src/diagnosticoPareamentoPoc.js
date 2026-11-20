
/* =========================================================
   MAGIKA CRM
   Diagnostico de pareamento WhatsApp - POC

   Nao envia mensagens.
   Nao cria grupos.
   Nao adiciona ou remove participantes.
   Nao executa workers.
   ========================================================= */

import makeWASocket, {
  useMultiFileAuthState,
  fetchLatestBaileysVersion,
  DisconnectReason
} from '@whiskeysockets/baileys'

import qrcode from 'qrcode-terminal'
import pino from 'pino'
import { resolve, isAbsolute } from 'node:path'
import { mkdir } from 'node:fs/promises'

/* -------------------------
   1. CONFIGURACAO
------------------------- */

const expected = (
  process.env.WA_POC_NUMERO_AUTORIZADO || ''
).replace(/\D/g, '')

if (!/^\d{11,15}$/.test(expected)) {
  throw new Error(
    'Defina WA_POC_NUMERO_AUTORIZADO com DDI e DDD.'
  )
}

if (process.env.WA_POC_AUTORIZO_VINCULO !== 'SIM') {
  throw new Error(
    'Defina WA_POC_AUTORIZO_VINCULO=SIM.'
  )
}

const authDir =
  process.env.WA_AUTH_DIR || resolve('.wa-poc-session')

if (!isAbsolute(authDir)) {
  throw new Error('WA_AUTH_DIR deve ser absoluto.')
}

if (resolve(authDir) === resolve('auth_info_baileys')) {
  throw new Error(
    'Use uma pasta isolada, diferente da sessao operacional.'
  )
}

const MAX_RESTARTS = 3
const TIMEOUT_MS = 120000

/* -------------------------
   2. AUTENTICACAO
------------------------- */

await mkdir(authDir, { recursive: true })

const { state, saveCreds } =
  await useMultiFileAuthState(authDir)

let version

try {
  const latest = await fetchLatestBaileysVersion()
  version = latest.version
} catch {
  console.log('Usando versao padrao do Baileys.')
}

/* -------------------------
   3. CONTROLE DA EXECUCAO
------------------------- */

let activeConnection = null
let finished = false
let restartCount = 0
let pendingSave = Promise.resolve()

const timeout = setTimeout(() => {
  void finish(1, 'Tempo limite de 120 segundos atingido.')
}, TIMEOUT_MS)

function interrupt() {
  void finish(130, 'Interrompido pelo operador.')
}

process.on('SIGINT', interrupt)

function waitForSaves(onDrained) {
  const queued = pendingSave
  return queued.then(() => {
    if (queued !== pendingSave) return waitForSaves(onDrained)
    onDrained?.()
  })
}

function stop(connection) {
  if (!connection || connection.stopped) return

  connection.stopped = true
  const { socket, onConnectionUpdate } = connection
  socket.ev.off('connection.update', onConnectionUpdate)
  socket.end(undefined)
}

function detachCredentials(connection) {
  if (!connection) return

  connection.socket.ev.off('creds.update', connection.onCredsUpdate)
  activeConnection = null
}

async function finish(code, message) {
  if (finished) return

  finished = true
  clearTimeout(timeout)
  const originalCode = code

  try {
    stop(activeConnection)
  } catch {
    console.log('Falha ao encerrar o socket.')
    if (code === 0) code = 1
  }
  try {
    await waitForSaves(() => detachCredentials(activeConnection))
  } catch {
    detachCredentials(activeConnection)
    console.log('Falha ao salvar credenciais de autenticacao.')
    if (code !== 130) code = 1
  } finally {
    process.off('SIGINT', interrupt)
  }

  if (originalCode !== 0 || code === 0) {
    console.log(message)
  }
  process.exitCode = code
}

/* -------------------------
   4. IDENTIDADE
------------------------- */

function verificarIdentidade(socket) {
  const user = socket.user
  const numbers = new Set()

  for (const id of [user?.id, user?.jid]) {
    const match = /^(\d{11,15})(?::\d+)?@s\.whatsapp\.net$/.exec(id || '')
    if (match) numbers.add(match[1])
  }

  const digits = numbers.size === 1 ? numbers.values().next().value : ''
  const masked = digits
    ? digits.slice(0, 4) + '*'.repeat(digits.length - 6) + digits.slice(-2)
    : '[indisponivel]'

  console.log('Numero da sessao (mascarado):', masked)

  if (digits === expected) {
    return finish(
      0,
      'Identidade correspondente ao numero autorizado. ' +
      'Sessao POC autenticada; nenhuma automacao executada.'
    )
  }

  return finish(
    2,
    'Nao foi possivel confirmar a identidade pelo ' +
    'identificador da sessao. Nao autorize workers. ' +
    'Pode ser necessario verificar mapeamento LID/PN.'
  )
}

/* -------------------------
   5. CONEXAO WHATSAPP
------------------------- */

function connect() {
  const socket = makeWASocket({
    ...(version && { version }),
    auth: state,
    logger: pino({ level: 'silent' }),
    markOnlineOnConnect: false,
    syncFullHistory: false
  })

  const current = { socket, restarting: false, stopped: false, onCredsUpdate, onConnectionUpdate }
  activeConnection = current
  socket.ev.on('creds.update', onCredsUpdate)
  socket.ev.on('connection.update', onConnectionUpdate)

  function onCredsUpdate() {
    if (activeConnection !== current) return

    pendingSave = pendingSave.then(() => saveCreds())
    void pendingSave.catch(() => finish(1, 'Diagnostico encerrado por falha na persistencia.'))
  }

  function onConnectionUpdate(update) {
    if (finished || activeConnection !== current) return

    void handleConnectionUpdate(update).catch(() => {
      return finish(1, 'Falha ao processar a conexao WhatsApp.')
    })
  }

  async function handleConnectionUpdate({ connection, qr, lastDisconnect }) {
    if (connection === 'close') {
      const code = lastDisconnect?.error?.output?.statusCode

      if (code === DisconnectReason.loggedOut) {
        return finish(
          1,
          'WhatsApp rejeitou ou encerrou a autenticacao ' +
          '(401). Nenhum worker foi executado.'
        )
      }

      if (code !== DisconnectReason.restartRequired) {
        return finish(
          1,
          'Conexao encerrada (codigo ' + (code ?? 'desconhecido') +
          '). Nenhum worker foi executado.'
        )
      }

      if (current.restarting) return
      if (restartCount >= MAX_RESTARTS) {
        return finish(1, 'Limite de reinicializacoes atingido.')
      }

      current.restarting = true
      restartCount++
      console.log(
        'WhatsApp solicitou reinicializacao ' +
        `(${restartCount}/${MAX_RESTARTS}).`
      )

      // O Baileys emite close ao encerrar o socket. Mantem o listener
      // de credenciais ativo ate concluir a transicao.
      await waitForSaves()
      if (finished || activeConnection !== current) return

      stop(current)

      // Aceita atualizacoes do socket antigo enquanto a fila e drenada.
      await waitForSaves(() => {
        if (!finished) detachCredentials(current)
      })
      if (finished) return

      console.log('Credenciais persistidas. Iniciando nova conexao.')
      connect()
      return
    }

    if (current.restarting) return

    if (qr) {
      console.log(
        'No celular: WhatsApp > Aparelhos conectados > ' +
        'Vincular aparelho. Leia o QR abaixo.'
      )
      qrcode.generate(qr, { small: true })
    }

    if (connection === 'open') {
      await waitForSaves()
      if (finished || activeConnection !== current || current.restarting) return

      return verificarIdentidade(socket)
    }
  }
}

try {
  connect()
} catch {
  await finish(1, 'Falha ao iniciar a conexao WhatsApp.')
}
