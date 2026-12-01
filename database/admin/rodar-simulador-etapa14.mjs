import { spawn } from 'node:child_process'
import { randomBytes } from 'node:crypto'
import { once } from 'node:events'
import { connect } from 'node:net'
import { createInterface } from 'node:readline'
import { setTimeout as esperar } from 'node:timers/promises'
import { fileURLToPath } from 'node:url'

async function executarCliente({ porta, execucaoId, token }) {
  const jid = 'mg-int-' + execucaoId + '@g.us'
  const url = 'http://127.0.0.1:' + porta + '/' + execucaoId + '/consultar/' + encodeURIComponent(jid)
  const autorizado = await fetch(url, {
    method: 'POST', headers: { authorization: 'Bearer ' + token },
    redirect: 'error', signal: AbortSignal.timeout(10000)
  })
  if (autorizado.status !== 200) {
    await autorizado.body?.cancel()
    throw new Error('Status HTTP autorizado inesperado.')
  }
  const resultado = await autorizado.json()
  if (resultado?.disponivel !== true) throw new Error('Resposta HTTP autorizada inesperada.')
  console.log('HTTP 200 com token valido')

  let invalido
  do { invalido = randomBytes(32).toString('hex') } while (invalido === token)
  for (const [caso, headers] of [
    ['sem token', {}], ['com token invalido', { authorization: 'Bearer ' + invalido }]
  ]) {
    const resposta = await fetch(url, {
      method: 'POST', headers, redirect: 'error', signal: AbortSignal.timeout(5000)
    })
    await resposta.body?.cancel()
    if (resposta.status !== 401) throw new Error('Negativa HTTP inesperada.')
    console.log('HTTP 401 ' + caso)
  }
}

async function contarSessoes(cfg, conectado = () => {}) {
  const { Client } = await import('pg')
  const conexao = new Client({
    host: '127.0.0.1', port: 55432, database: cfg.banco, user: cfg.usuario, password: cfg.senha,
    connectionTimeoutMillis: 2000, statement_timeout: 3000,
    options: '-c default_transaction_read_only=on'
  })
  try {
    await conexao.connect()
    conectado()
    const { rows: [linha] } = await conexao.query(
      'SELECT count(*)::int AS total FROM pg_catalog.pg_stat_activity ' +
      'WHERE datname = current_database() AND usename = current_user AND application_name = $1',
      ['magika-ipc-' + cfg.execucaoId]
    )
    return linha.total
  } finally {
    await conexao.end()
  }
}

function confirmarPortaLiberada(porta) {
  return new Promise((resolve, reject) => {
    const socket = connect({ host: '127.0.0.1', port: porta })
    const falha = () => {
      socket.destroy()
      reject(new Error('Liberacao da porta nao confirmada.'))
    }
    socket.setTimeout(2000, falha)
    socket.once('connect', falha)
    socket.once('error', erro => erro.code === 'ECONNREFUSED' ? resolve() : falha())
  })
}

let fase = 'stdin'
function marcarFase(nome) {
  fase = nome
  console.log('FASE=' + nome)
}

async function executarAutoridade(cfg, linhas) {
  marcarFase('preflight_autenticacao_pg')
  if (await contarSessoes(cfg, () => marcarFase('preflight_sessoes_pg')) !== 0) throw new Error('Ja existe sessao de banco com o ID informado.')
  const script = fileURLToPath(new URL('../../src/servidorWhatsAppSimulado.js', import.meta.url))
  marcarFase('iniciar_node_servidor')
  const filho = spawn(process.execPath, [script, '--diagnostico-etapa14'], {
    stdio: ['pipe', 'pipe', 'pipe'], windowsHide: true
  })
  const saiu = new Promise(resolve => {
    filho.once('close', (codigo, sinal) => resolve([codigo, sinal]))
  })
  let erroProcesso
  filho.on('error', erro => { erroProcesso = erro })
  // Drain stderr without forwarding arbitrary child output.
  filho.stderr.resume()
  const saida = createInterface({ input: filho.stdout })
  const primeiraLinha = saida[Symbol.asyncIterator]()
  const limite = new AbortController()
  filho.stdin.on('error', () => {})
  try {
    marcarFase('stdin_servidor')
    filho.stdin.write(JSON.stringify({
      banco: cfg.banco, usuario: cfg.usuario, senha: cfg.senha,
      porta: 0, portaBanco: 55432, execucaoId: cfg.execucaoId, titularId: cfg.execucaoId,
      token: cfg.token, expiraEm: cfg.expiraEm, somenteLeitura: true
    }) + '\n')
    delete cfg.token
    const timeout = esperar(12_000, { timeout: true }, { signal: limite.signal, ref: false })
    let porta
    let sessaoConfirmada = false
    while (!porta) {
      const linha = await Promise.race([primeiraLinha.next(), timeout])
      if (linha.timeout) {
        console.log('PRONTIDAO=timeout')
        throw new Error('Tempo de prontidao excedido.')
      }
      if (linha.done) {
        const [codigo, sinal] = await saiu
        console.log('SAIDA_SERVIDOR=' + (codigo ?? sinal ?? 'indisponivel'))
        throw erroProcesso ?? new Error('Servidor encerrou antes da prontidao.')
      }
      if (/^FASE_SERVIDOR=(?:stdin|json|dependencia_pg|autenticacao_pg|permissoes_pg|papel_incompativel|confirmar_sessao_servidor|bind_http)$/.test(linha.value)) {
        console.log(linha.value)
        fase = linha.value.slice('FASE_SERVIDOR='.length)
      } else if (/^FALHA_SERVIDOR=(?:stdin|json|dependencia_pg|autenticacao_pg|permissoes_pg|papel_incompativel|confirmar_sessao_servidor|bind_http):(?:[0-9A-Z]{5}|ECONNREFUSED|ECONNRESET|ETIMEDOUT|EADDRINUSE|EACCES|ERR_MODULE_NOT_FOUND|sem_codigo)$/.test(linha.value)) {
        console.log(linha.value)
      } else if (linha.value === 'SESSAO_SERVIDOR=confirmada') {
        sessaoConfirmada = true
      } else if (/^[0-9]{1,5}$/.test(linha.value)) {
        porta = Number(linha.value)
        if (porta < 1 || porta > 65535) throw new Error('Porta de prontidao invalida.')
      } else {
        throw new Error('Protocolo de prontidao inesperado.')
      }
    }
    marcarFase('validar_prontidao_servidor')
    if (!sessaoConfirmada) throw new Error('Sessao de banco nao confirmada.')
    if (filho.exitCode !== null || filho.signalCode !== null) throw new Error('Servidor saiu antes de publicar a porta.')
    console.log('PORTA=' + porta)
    marcarFase('aguardar_encerramento')
    await Promise.race([
      linhas.next(),
      saiu.then(([codigo, sinal]) => {
        console.log('SAIDA_SERVIDOR=' + (codigo ?? sinal ?? 'indisponivel'))
        throw new Error('Servidor encerrou antes da solicitacao.')
      }),
      esperar(Math.max(0, cfg.expiraEm - Date.now()), undefined, { signal: limite.signal, ref: false })
    ])
    marcarFase('encerrar_servidor')
    filho.stdin.end('{"acao":"encerrar"}\n')
    const [codigo] = await Promise.race([
      saiu, esperar(10_000, [], { signal: limite.signal, ref: false })
    ])
    if (codigo !== 0) throw new Error('Encerramento normal do servidor nao confirmado.')
    marcarFase('verificar_porta_liberada')
    await confirmarPortaLiberada(porta)
    marcarFase('verificar_sessao_liberada')
    const prazo = Date.now() + 5000
    for (;;) {
      try {
        if (await contarSessoes(cfg) === 0) break
      } catch (erro) {
        // PostgreSQL may still be releasing the server's only connection slot.
        if (erro.code !== '53300' || Date.now() >= prazo) throw erro
      }
      if (Date.now() >= prazo) throw new Error('Sessao do servidor ainda presente no PostgreSQL.')
      await esperar(200)
    }
    console.log('Servidor encerrou com codigo 0. Porta recusou conexao. Sessoes do servidor: 0.')
  } finally {
    limite.abort()
    filho.stdin.destroy()
    if (filho.exitCode === null && filho.signalCode === null && filho.pid) filho.kill()
    await saiu
    saida.close()
  }
}

const entrada = createInterface({ input: process.stdin, crlfDelay: Infinity })
try {
  const linhas = entrada[Symbol.asyncIterator]()
  let { value } = await linhas.next()
  if (process.argv[2] === 'autoridade') marcarFase('json_runner')
  if (typeof value !== 'string' || !/^[A-Za-z0-9+/]+={0,2}$/.test(value)) throw new Error('Envelope invalido.')
  const bytes = Buffer.from(value, 'base64')
  value = undefined
  let cfg
  try { cfg = JSON.parse(bytes.toString('utf8')) } finally { bytes.fill(0) }
  const validade = cfg.expiraEm - Date.now()
  if (!/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/.test(cfg.execucaoId) ||
      !/^[a-f0-9]{64}$/.test(cfg.token) || !Number.isSafeInteger(cfg.expiraEm) ||
      validade <= 0 || validade > 5 * 60_000) throw new Error('Parametros do ensaio invalidos.')
  if (process.argv[2] === 'executor') {
    fase = 'http_executor'
    if (!Number.isInteger(cfg.porta) || cfg.porta < 1 || cfg.porta > 65535) throw new Error('Porta invalida.')
    try { await executarCliente(cfg) } finally { delete cfg.token }
  } else if (process.argv[2] === 'autoridade' &&
      cfg.banco === 'magika_adaptador_b178e92c' && /^magika_login_[a-z0-9_]+$/.test(cfg.usuario) && cfg.senha) {
    await executarAutoridade(cfg, linhas)
  } else {
    throw new Error('Perfil ou configuracao de PostgreSQL incompativel.')
  }
} catch (erro) {
  // Mensagens externas podem conter detalhes do ambiente ou do banco.
  const codigo = /^(?:[0-9A-Z]{5}|ECONNREFUSED|ECONNRESET|ETIMEDOUT|ENOENT|EACCES|ERR_MODULE_NOT_FOUND)$/.test(erro?.code)
    ? erro.code : 'sem_codigo'
  console.log('FALHA=' + fase + ':' + codigo)
  process.exitCode = 1
} finally {
  entrada.close()
  process.stdin.destroy()
}
