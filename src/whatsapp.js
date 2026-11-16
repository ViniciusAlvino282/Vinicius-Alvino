// Gerenciador de conexão com o WhatsApp (Baileys) com reconexão automática.
// Este arquivo só exporta; para parear o número use `npm run conectar`.

import makeWASocket, {
  useMultiFileAuthState,
  DisconnectReason,
  fetchLatestBaileysVersion
} from '@whiskeysockets/baileys'

import qrcode from 'qrcode-terminal'
import pino from 'pino'

const AUTH_DIR = process.env.WA_AUTH_DIR || './auth_info_baileys'
const LOG_LEVEL = process.env.WA_LOG_LEVEL || 'warn'

export function createWhatsApp({ onLoggedOut } = {}) {
  const logger = pino({ level: LOG_LEVEL })

  let sock = null
  let open = false
  let stopped = false
  let tentativas = 0
  let waiters = []

  function resolverEsperas() {
    for (const w of waiters) w.resolve()
    waiters = []
  }

  function rejeitarEsperas(erro) {
    for (const w of waiters) w.reject(erro)
    waiters = []
  }

  function reconectar(delayMs) {
    if (stopped) return
    setTimeout(() => {
      conectar().catch(erro => {
        console.error('Erro ao conectar:', erro.message)
        reconectar(Math.min(30000, 2000 * 2 ** tentativas++))
      })
    }, delayMs)
  }

  async function conectar() {
    if (stopped) return

    const { state, saveCreds } = await useMultiFileAuthState(AUTH_DIR)

    let version
    try {
      ;({ version } = await fetchLatestBaileysVersion())
    } catch {
      // sem rede para buscar a versão: usa a padrão da biblioteca
    }

    const atual = makeWASocket({
      ...(version && { version }),
      auth: state,
      logger,
      markOnlineOnConnect: false // não rouba as notificações do celular
    })
    sock = atual

    atual.ev.on('creds.update', saveCreds)

    atual.ev.on('connection.update', ({ connection, lastDisconnect, qr }) => {
      if (atual !== sock) return // evento de um socket antigo

      if (qr) {
        console.log('\nEscaneie o QR Code pelo WhatsApp (Aparelhos conectados):')
        qrcode.generate(qr, { small: true })
      }

      if (connection === 'connecting') console.log('Conectando ao WhatsApp...')

      if (connection === 'open') {
        open = true
        tentativas = 0
        console.log('WhatsApp conectado.')
        resolverEsperas()
      }

      if (connection === 'close') {
        open = false
        if (stopped) return // fechamento intencional (stop): sem mensagem nem reconexão
        const code = lastDisconnect?.error?.output?.statusCode

        if (code === DisconnectReason.loggedOut) {
          stopped = true
          const erro = new Error('Sessao encerrada pelo WhatsApp. Apague a pasta de sessao e pareie de novo.')
          console.error(erro.message)
          rejeitarEsperas(erro)
          onLoggedOut?.(erro)
          return
        }

        // restartRequired (515) é normal logo após ler o QR: reconecta na hora.
        const delay =
          code === DisconnectReason.restartRequired
            ? 0
            : Math.min(30000, 2000 * 2 ** tentativas++)

        console.error(`Conexao fechada (codigo ${code ?? 'desconhecido'}). Reconectando em ${Math.round(delay / 1000)}s...`)
        reconectar(delay)
      }
    })
  }

  return {
    start() {
      reconectar(0)
    },
    isOpen: () => open,
    socket: () => sock,
    waitOpen(timeoutMs = 120000) {
      if (open) return Promise.resolve()
      return new Promise((resolve, reject) => {
        const t = setTimeout(
          () => reject(new Error('Tempo esgotado esperando a conexao do WhatsApp.')),
          timeoutMs
        )
        waiters.push({
          resolve: () => { clearTimeout(t); resolve() },
          reject: erro => { clearTimeout(t); reject(erro) }
        })
      })
    },
    stop() {
      stopped = true
      open = false
      try { sock?.end(undefined) } catch { /* já fechado */ }
    }
  }
}