import { mkdir, realpath } from 'node:fs/promises'
import { bloquearSessao, ErroBloqueioSessao } from './bloqueioSessao.js'
import { candidatoPnBrasileiro, normalizarJid, normalizarTelefone } from './baileysGrupos.js'

export { bloquearSessao } from './bloqueioSessao.js'

async function confirmarPnBrasileiro(socket, telefone, pn) {
  const resposta = await socket.onWhatsApp(telefone)
  if (resposta?.length !== 1 || resposta[0].exists !== true) return false
  const { jid, lid } = resposta[0]
  const pnConsultado = normalizarTelefone(jid)
  const lidProprio = normalizarJid(socket.user?.lid)
  return pnConsultado === pn || (pnConsultado === telefone &&
    lidProprio?.endsWith('@lid') && normalizarJid(lid) === lidProprio)
}

async function carregarBaileys() {
  const baileys = await import('@whiskeysockets/baileys')
  const versao = process.env.WA_BAILEYS_VERSION
  if (versao && !/^\d{1,10}\.\d{1,10}\.\d{1,10}$/.test(versao)) {
    throw new Error('WA_BAILEYS_VERSION invalida.')
  }
  const { default: pino } = await import('pino')
  return {
    criarSocket: versao ? options => baileys.default({ ...options, version: versao.split('.').map(Number) }) : baileys.default,
    carregarSessao: baileys.useMultiFileAuthState,
    motivos: baileys.DisconnectReason,
    logger: pino({ level: 'silent' })
  }
}

export function createWhatsApp({
  onLoggedOut,
  permitirPareamento = false,
  contaAutorizada = process.env.WA_CONTA_AUTORIZADA,
  pasta = process.env.WA_AUTH_DIR || './auth_info_baileys',
  carregar = carregarBaileys,
  bloquear = bloquearSessao
} = {}) {
  const modosWorkers = ['WORKER_MODE','WORKER_CRIACAO_MODE','WORKER_INCLUSAO_MODE','WORKER_GRUPOS_MODE']
  if (modosWorkers.some(nome => process.env[nome]?.trim().toUpperCase() === 'INTEGRACAO')) {
    throw new Error('Sessão WhatsApp real indisponível em INTEGRACAO.')
  }
  let sock
  let aberto = false
  let iniciado = false
  let encerrado = false
  let timer
  let tentativas = 0
  let inicializacao = Promise.resolve()
  let gravacoes = Promise.resolve()
  let liberar
  let desligarEventos
  let encerramento
  let falha
  const esperas = new Set()
  const telefone = normalizarTelefone(contaAutorizada)

  function finalizarEsperas(erro) {
    for (const concluir of esperas) concluir(erro)
  }

  function stop(erro = new Error('Sessao WhatsApp encerrada.')) {
    if (encerramento) return encerramento
    encerrado = true
    aberto = false
    falha = erro
    clearTimeout(timer)
    finalizarEsperas(erro)
    desligarEventos?.()
    try { sock?.end(undefined) } catch { /* socket ja encerrado */ }
    sock = undefined
    encerramento = inicializacao.then(async () => {
      await gravacoes
      await liberar?.()
    })
    return encerramento
  }

  function falhar(mensagem) {
    const erro = new Error(mensagem)
    stop(erro).catch(() => console.error('Falha ao liberar sessao WhatsApp.'))
    return erro
  }

  function conectarDepois(atraso) {
    if (encerrado) return
    timer = setTimeout(() => {
      inicializacao = conectar().catch(erro => {
        if (erro instanceof ErroBloqueioSessao) {
          console.error(erro.message)
          return falhar(erro.message)
        }
        return falhar('Falha ao inicializar sessao WhatsApp.')
      })
    }, atraso)
  }

  async function conectar() {
    if (!permitirPareamento && !telefone) throw new Error('WA_CONTA_AUTORIZADA obrigatoria.')
    if (permitirPareamento) await mkdir(pasta, { recursive: true })
    liberar ??= await bloquear(pasta)
    if (encerrado) return
    const { criarSocket, carregarSessao, motivos, logger } = await carregar()
    if (encerrado) return
    const { state, saveCreds } = await carregarSessao(pasta)
    if (encerrado) return
    const pnPersistido = normalizarTelefone(state.creds?.me?.id)
    if (!permitirPareamento && (state.creds?.registered !== true ||
        (pnPersistido !== telefone && !candidatoPnBrasileiro(telefone, pnPersistido)))) {
      throw new Error('Credenciais da conta autorizada indisponiveis.')
    }

    const atual = criarSocket({
      auth: state, logger, markOnlineOnConnect: false, printQRInTerminal: false,
      // Baileys consulta getMessage ao receber retry. O journal não fornece conteúdo para retransmissão.
      getMessage: async () => undefined
    })
    sock = atual
    let validando = false
    function salvar() {
      if (sock !== atual || encerrado) return
      gravacoes = gravacoes.then(() => saveCreds()).catch(() => {
        falhar('Falha ao persistir credenciais WhatsApp.')
      })
    }
    async function atualizar({ connection, lastDisconnect, qr }) {
      if (sock !== atual || encerrado) return
      if (qr) {
        if (!permitirPareamento) {
          falhar('Novo pareamento bloqueado.')
          return
        }
        import('qrcode-terminal').then(({ default: terminal }) => {
          if (!encerrado && sock === atual) terminal.generate(qr, { small: true })
        }).catch(() => falhar('Falha ao exibir QR de pareamento.'))
      }
      if (connection === 'open') {
        if (aberto || validando) return
        const pn = normalizarTelefone(atual.user?.id)
        if ((!permitirPareamento || telefone) && pn !== telefone) {
          validando = true
          const confirmado = pn === pnPersistido && candidatoPnBrasileiro(telefone, pn) &&
            await confirmarPnBrasileiro(atual, telefone, pn).catch(() => false)
          if (sock !== atual || encerrado) return
          if (!confirmado) {
            falhar('Conta conectada diverge da conta autorizada.')
            return
          }
        }
        if (permitirPareamento && state.creds.registered !== true) {
          state.creds.registered = true
          salvar()
        }
        aberto = true
        tentativas = 0
        finalizarEsperas()
      }
      if (connection === 'close') {
        aberto = false
        desligarEventos()
        sock = undefined
        const codigo = lastDisconnect?.error?.output?.statusCode
        if (codigo === motivos.loggedOut) {
          const erro = falhar('Sessao encerrada pelo WhatsApp.')
          encerramento.then(() => onLoggedOut?.(erro)).catch(() => {})
          return
        }
        if (codigo === motivos.restartRequired) {
          if (permitirPareamento) console.error('Baileys 515 (restartRequired): reconectando apos gravar credenciais.')
          gravacoes.then(() => conectarDepois(0))
          return
        }
        const motivo = Number.isInteger(codigo) ? ` (Baileys ${codigo})` : ''
        finalizarEsperas(new Error(`Conexao WhatsApp fechada${motivo}.`))
        const atraso = Math.min(30000, 2000 * 2 ** tentativas++)
        gravacoes.then(() => conectarDepois(atraso))
      }
    }
    desligarEventos = () => {
      atual.ev.off('creds.update', salvar)
      atual.ev.off('connection.update', atualizar)
    }
    atual.ev.on('creds.update', salvar)
    atual.ev.on('connection.update', atualizar)
  }

  return {
    start() {
      if (iniciado || encerrado) return
      iniciado = true
      conectarDepois(0)
    },
    isOpen: () => aberto,
    socket: () => sock,
    waitOpen(timeoutMs = 120000) {
      if (aberto) return Promise.resolve()
      if (encerrado) return Promise.reject(falha)
      return new Promise((resolve, reject) => {
        function concluir(erro) {
          clearTimeout(prazo)
          esperas.delete(concluir)
          if (erro) reject(erro)
          else resolve()
        }
        const prazo = setTimeout(() => concluir(new Error('Tempo esgotado esperando WhatsApp.')), timeoutMs)
        esperas.add(concluir)
      })
    },
    stop
  }
}
