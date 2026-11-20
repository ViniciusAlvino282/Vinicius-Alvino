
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
import { dirname, resolve, isAbsolute } from 'node:path'
import { fileURLToPath } from 'node:url'
import { lstat, mkdir, readdir, realpath } from 'node:fs/promises'
import { avaliarIdentidade, temPadraoNonoDigito } from './avaliadorIdentidade.js'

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

const modoHomologacao = process.env.WA_POC_MODO_HOMOLOGACAO === 'SIM'
const consultaAutorizada = process.env.WA_POC_AUTORIZO_CONSULTA_IDENTIDADE === 'SIM'

if (consultaAutorizada && !modoHomologacao) {
  throw new Error('A consulta de identidade exige WA_POC_MODO_HOMOLOGACAO=SIM.')
}

async function validarSessaoHomologacao(diretorio) {
  const projeto = resolve(dirname(fileURLToPath(import.meta.url)), '..')
  const pastaAutorizada = resolve(await realpath(projeto), '.wa-poc-homologacao-02')
  if (diretorio !== pastaAutorizada) {
    throw new Error('WA_AUTH_DIR deve apontar para o caminho absoluto canonico da sessao de homologacao.')
  }

  const info = await lstat(pastaAutorizada).catch(() => null)
  if (!info?.isDirectory() || info.isSymbolicLink() ||
      await realpath(pastaAutorizada).catch(() => null) !== pastaAutorizada) {
    throw new Error('A sessao de homologacao deve ser um diretorio existente, sem redirecionamento.')
  }

  const arquivos = await readdir(pastaAutorizada).catch(() => null)
  if (!arquivos) throw new Error('Nao foi possivel validar os arquivos da sessao de homologacao.')
  for (const nome of arquivos) {
    const arquivo = await lstat(resolve(pastaAutorizada, nome)).catch(() => null)
    if (!arquivo?.isFile() || arquivo.nlink !== 1) {
      throw new Error('A sessao de homologacao deve conter somente arquivos regulares sem vinculos.')
    }
  }

  return pastaAutorizada
}

const authDir = modoHomologacao
  ? await validarSessaoHomologacao(process.env.WA_AUTH_DIR)
  : process.env.WA_AUTH_DIR || resolve('.wa-poc-session')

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
const IDENTITY_QUERY_TIMEOUT_MS = 5000

/* -------------------------
   2. AUTENTICACAO
------------------------- */

if (!modoHomologacao) await mkdir(authDir, { recursive: true })

const { state, saveCreds } =
  await useMultiFileAuthState(authDir)

if (modoHomologacao && !state.creds.me?.id) {
  throw new Error('A sessao de homologacao nao possui estado de login reutilizavel.')
}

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
  connection.identityQuery.abort()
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

function classificarIdentificador(id) {
  if (id == null || id === '') return { tipo: 'ausente' }
  if (typeof id !== 'string') return { tipo: 'invalido' }

  const pn = /^(\d{11,15})(?::\d+)?@s\.whatsapp\.net$/.exec(id)
  if (pn) return { tipo: 'PN', valor: pn[1] }

  const lid = /^(\d+)(?::\d+)?@lid$/.exec(id)
  if (lid) return { tipo: 'LID', valor: lid[1] }

  if (id.endsWith('@s.whatsapp.net')) return { tipo: 'PN invalido' }
  if (id.endsWith('@lid')) return { tipo: 'LID invalido' }
  return { tipo: 'dominio nao reconhecido' }
}

function compararIdentificadores(valores) {
  if (valores.length < 2) return 'sem par comparavel'
  return new Set(valores).size === 1 ? 'coincidem' : 'divergem'
}

function classificarRespostaIdentidade(response, lidSessao) {
  if (response == null || (Array.isArray(response) && response.length === 0)) {
    return ['inconclusivo', 'resposta_vazia']
  }
  if (!Array.isArray(response)) return ['inconclusivo', 'resposta_invalida']
  if (response.length !== 1) return ['inconclusivo', 'respostas_multiplas']

  const [result] = response
  if (result?.exists !== true) return ['inconclusivo', 'resposta_incompleta']

  const pn = classificarIdentificador(result?.jid)
  const lid = classificarIdentificador(result?.lid)
  const evidencia = {
    status: 'positiva_unica',
    pnRetornado: pn.tipo === 'PN' ? pn.valor : undefined,
    lidRetornado: lid.tipo === 'LID' ? lid.valor : undefined
  }
  let pnRetornado = 'invalido'
  if (pn.tipo === 'PN') {
    if (pn.valor === expected) pnRetornado = 'exato'
    else if (temPadraoNonoDigito(pn.valor, expected)) pnRetornado = 'nono_digito'
    else pnRetornado = 'divergente'
  }
  let lidRetornado = 'inconclusivo'
  if (lid.tipo === 'LID' && lidSessao) {
    lidRetornado = lid.valor === lidSessao ? 'coincidente' : 'divergente'
  }

  if (pnRetornado === 'invalido' || lidRetornado === 'inconclusivo') {
    return ['inconclusivo', 'resposta_incompleta', pnRetornado, lidRetornado, evidencia]
  }
  if (pnRetornado !== 'exato') {
    return ['inconclusivo', 'pn_retornado_diferente', pnRetornado, lidRetornado, evidencia]
  }
  return lidRetornado === 'coincidente'
    ? ['correspondente', 'lid_coincide', pnRetornado, lidRetornado, evidencia]
    : ['divergente', 'lid_diferente', pnRetornado, lidRetornado, evidencia]
}

async function consultarIdentidade(socket, lidSessao, signal) {
  let timer
  let cancelar
  const limite = new Promise(resolve => {
    cancelar = () => resolve(['inconclusivo', 'consulta_interrompida'])
    signal.addEventListener('abort', cancelar, { once: true })
    timer = setTimeout(() => {
      resolve(['inconclusivo', 'tempo_limite', undefined, undefined, { status: 'timeout' }])
    }, IDENTITY_QUERY_TIMEOUT_MS)
  })

  try {
    return await Promise.race([
      limite,
      Promise.resolve(socket.onWhatsApp(expected)).then(
        response => classificarRespostaIdentidade(response, lidSessao)
      )
    ])
  } catch {
    return ['inconclusivo', 'erro_consulta']
  } finally {
    clearTimeout(timer)
    signal.removeEventListener('abort', cancelar)
  }
}

async function verificarIdentidade(current) {
  const { socket, identityQuery } = current
  const user = socket.user
  const id = classificarIdentificador(user?.id)
  const jid = classificarIdentificador(user?.jid)
  const lid = classificarIdentificador(user?.lid)
  const pns = [id, jid].filter(campo => campo.tipo === 'PN').map(campo => campo.valor)
  const lids = [id, jid, lid].filter(campo => campo.tipo === 'LID').map(campo => campo.valor)
  const distinctPns = new Set(pns)

  console.log(`Identificadores da sessao (tipos): id=${id.tipo}; jid=${jid.tipo}; lid=${lid.tipo}.`)
  console.log(`Consistencia dos identificadores: PN=${compararIdentificadores(pns)}; LID=${compararIdentificadores(lids)}.`)
  const pnSessao = distinctPns.size === 1 ? pns[0] : undefined
  const lidSessao = lid.tipo === 'LID' && new Set(lids).size === 1 ? lid.valor : undefined
  const padraoNonoDigito = temPadraoNonoDigito(pnSessao, expected)
  console.log(`padrao_nono_digito=${padraoNonoDigito ? 'sim' : 'nao'}`)

  function registrarAvaliacao(consulta) {
    const { estado, motivo } = avaliarIdentidade({ pnAutorizado: expected, pnSessao, lidSessao, consulta })
    console.log(`avaliacao_identidade=${estado} motivo=${motivo}`)
  }

  if (distinctPns.size === 1 && distinctPns.has(expected)) {
    registrarAvaliacao()
    return finish(
      0,
      'Identidade correspondente ao numero autorizado. ' +
      'Sessao POC autenticada; nenhuma automacao executada.'
    )
  }

  let motivo
  if (distinctPns.size === 0) {
    motivo = 'nenhum PN valido em id ou jid'
  } else if (distinctPns.size > 1) {
    motivo = 'PNs da sessao divergentes'
  } else {
    motivo = 'PN da sessao diferente do numero autorizado ' +
      `(digitos: sessao=${pns[0].length}; autorizado=${expected.length})`
  }

  let consulta
  if (padraoNonoDigito && consultaAutorizada) {
    if (finished || current.restarting || activeConnection !== current) return
    const [resultado, motivoConsulta, pnRetornado = 'invalido', lidRetornado = 'inconclusivo', evidencia] =
      !lidSessao
        ? ['inconclusivo', 'lid_sessao_ausente_ou_conflitante']
        : await consultarIdentidade(socket, lidSessao, identityQuery.signal)
    if (finished || current.restarting || activeConnection !== current) return
    consulta = evidencia
    console.log(`consulta_identidade=${resultado} motivo=${motivoConsulta}`)
    console.log(`pn_retornado=${pnRetornado} lid_retornado=${lidRetornado}`)
  }

  registrarAvaliacao(consulta)
  return finish(2, `Identidade nao confirmada: ${motivo}. Nao autorize workers.`)
}

/* -------------------------
   5. CONEXAO WHATSAPP
------------------------- */

function connect() {
  const socket = makeWASocket({
    ...(version && { version }),
    ...(modoHomologacao && { defaultQueryTimeoutMs: IDENTITY_QUERY_TIMEOUT_MS }),
    auth: state,
    logger: pino({ level: 'silent' }),
    markOnlineOnConnect: false,
    syncFullHistory: false
  })

  const current = {
    socket,
    restarting: false,
    stopped: false,
    identityStarted: false,
    identityQuery: new AbortController(),
    onCredsUpdate,
    onConnectionUpdate
  }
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
      if (modoHomologacao) {
        return finish(1, 'A sessao de homologacao solicitou novo vinculo. Reutilizacao interrompida.')
      }

      console.log(
        'No celular: WhatsApp > Aparelhos conectados > ' +
        'Vincular aparelho. Leia o QR abaixo.'
      )
      qrcode.generate(qr, { small: true })
    }

    if (connection === 'open') {
      await waitForSaves()
      if (finished || activeConnection !== current || current.restarting || current.identityStarted) return

      current.identityStarted = true
      return verificarIdentidade(current)
    }
  }
}

try {
  connect()
} catch {
  await finish(1, 'Falha ao iniciar a conexao WhatsApp.')
}
