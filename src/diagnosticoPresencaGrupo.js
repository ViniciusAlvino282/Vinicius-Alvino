import { hashPnMutacao } from './mutacaoWhatsApp.js'
import { lstat, realpath } from 'node:fs/promises'
import { isAbsolute, resolve } from 'node:path'
import { pathToFileURL } from 'node:url'
import { createBaileysGroupAdapter, ErroResolucaoIdentidade, normalizarTelefone } from './baileysGrupos.js'
import { bloquearSessao } from './whatsapp.js'
import { resumirErroInclusao } from './diagnosticoInclusaoBaileys.js'

const uuid = /^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$/i
const jidGrupo = /^\d+@g\.us$/

export async function diagnosticarPresenca(config, dependencias) {
  const { grupo, aluno, operacao, telefone, pasta, autorizado } = config
  const { carregarSessao, criarSocket, signal, timeoutMs = 30000, stat = lstat, canonico = realpath } = dependencias
  let modo = 'desconhecido'
  let etapa = 'configuracao'
  let motivoFalha
  let detalheResolucao
  let codigoWhatsApp = null

  function evidencia(presenca, motivo) {
    return {
      versao: 1,
      consultado_em: new Date().toISOString(),
      grupo_jid: jidGrupo.test(grupo) ? grupo : null,
      aluno_id: uuid.test(aluno) ? aluno : null,
      operacao_id: uuid.test(operacao) ? operacao : null,
      addressingMode: modo,
      etapa,
      codigo_whatsapp: codigoWhatsApp,
      ...(detalheResolucao && { detalhe_resolucao: detalheResolucao }),
      presenca,
      motivo,
      consulta_conclusiva: presenca !== 'inconclusiva',
      ...(presenca !== 'inconclusiva' && { pn_sha256: hashPnMutacao(normalizarTelefone(telefone) + '@s.whatsapp.net') }),
      membro_encontrado: presenca === 'inconclusiva' ? null : presenca === 'presente'
    }
  }

  const camposInvalidos = [
    ['WA_DIAGNOSTICO_AUTORIZO_LEITURA', autorizado],
    ['WA_DIAGNOSTICO_GRUPO_ID', jidGrupo.test(grupo)],
    ['WA_DIAGNOSTICO_ALUNO_ID', uuid.test(aluno)],
    ['WA_DIAGNOSTICO_OPERACAO_ID', uuid.test(operacao)],
    ['WA_DIAGNOSTICO_TELEFONE', Boolean(normalizarTelefone(telefone))],
    ['WA_AUTH_DIR', Boolean(pasta) && isAbsolute(pasta)]
  ].filter(([, valido]) => !valido).map(([campo]) => campo)

  if (camposInvalidos.length) {
    return {
      ...evidencia('inconclusiva', 'configuracao_invalida'),
      campos_invalidos: camposInvalidos
    }
  }

  etapa = 'sessao'
  let sessao
  try {
    const pastaReal = await canonico(pasta)
    const dir = await stat(pasta)
    const creds = await stat(resolve(pasta, 'creds.json'))
    if (pastaReal !== pasta || !dir.isDirectory() || dir.isSymbolicLink() ||
        !creds.isFile() || creds.isSymbolicLink() || creds.nlink !== 1) {
      return evidencia('inconclusiva', 'sessao_nao_reutilizavel')
    }
    sessao = await carregarSessao(pasta)
    if (!sessao.state?.creds?.me?.id) return evidencia('inconclusiva', 'sessao_nao_reutilizavel')
  } catch {
    return evidencia('inconclusiva', 'sessao_nao_reutilizavel')
  }

  if (signal?.aborted) return evidencia('inconclusiva', 'interrompida')

  etapa = 'conexao'
  let sock
  try {
    sock = criarSocket(sessao.state)
  } catch {
    return evidencia('inconclusiva', 'falha_conexao')
  }

  let aberto = false
  let interrupcao
  let liberarAbertura
  let liberarInterrupcao
  const abertura = new Promise(resolve => { liberarAbertura = resolve })
  const interrompida = new Promise(resolve => { liberarInterrupcao = resolve })
  let pendencias = Promise.resolve()
  let falhouPersistencia = false

  function parar(motivo) {
    if (interrupcao) return
    interrupcao = motivo
    aberto = false
    liberarInterrupcao()
  }

  const interromper = () => parar('interrompida')
  function conexao({ connection, qr }) {
    if (qr) parar('novo_pareamento_solicitado')
    else if (connection === 'close') parar(aberto ? 'conexao_perdida' : 'falha_conexao')
    else if (connection === 'open' && !interrupcao) {
      aberto = true
      liberarAbertura()
    }
  }

  function salvarCredenciais() {
    pendencias = pendencias.then(() => sessao.saveCreds()).catch(() => {
      falhouPersistencia = true
      parar('falha_persistencia')
    })
  }

  const timer = setTimeout(() => parar('tempo_limite'), timeoutMs)
  sock.ev.on('connection.update', conexao)
  sock.ev.on('creds.update', salvarCredenciais)
  signal?.addEventListener('abort', interromper, { once: true })

  // O adaptador recebe somente a superfície de leitura do socket.
  const socketLeitura = {
    get user() { return sock.user },
    async groupMetadata(jid) {
      etapa = 'consulta_metadados'
      motivoFalha = 'falha_comunicacao'
      const metadata = await sock.groupMetadata(jid)
      if (!aberto) throw new Error('conexao_encerrada')
      motivoFalha = 'metadados_invalidos'
      if (metadata?.id !== grupo || !Array.isArray(metadata.participants)) {
        throw new Error('metadados_invalidos')
      }

      etapa = 'modo_enderecamento'
      motivoFalha = 'modo_nao_suportado'
      if (!['pn', 'lid'].includes(metadata.addressingMode)) {
        throw new Error('modo_nao_suportado')
      }
      modo = metadata.addressingMode
      etapa = 'resolucao_pn_lid'
      motivoFalha = 'identidade_nao_resolvida'
      return metadata
    },
    onWhatsApp: typeof sock.onWhatsApp === 'function' ? async telefoneAlvo => {
      if (!aberto) throw new Error('conexao_encerrada')
      try {
        return await sock.onWhatsApp(telefoneAlvo)
      } catch (erro) {
        if (aberto) motivoFalha = 'falha_comunicacao'
        throw erro
      }
    } : undefined
  }
  const adapter = createBaileysGroupAdapter({ isOpen: () => aberto, socket: () => socketLeitura })
  let presenca = 'inconclusiva'
  let motivo

  try {
    await Promise.race([abertura, interrompida])
    if (!interrupcao) {
      const consulta = adapter.consultarGrupo(grupo, telefone, null, {
        aoComparar() {
          if (!aberto) throw new Error('conexao_encerrada')
          etapa = 'comparacao_participantes'
          motivoFalha = 'falha_comparacao'
        }
      })
      const estado = await Promise.race([consulta, interrompida])
      if (!interrupcao) {
        etapa = 'classificacao_presenca'
        motivoFalha = 'falha_classificacao'
        if (estado.identificacaoAmbigua || estado.conflitoIdentificacao) {
          motivo = 'identificacao_ambigua_ou_conflitante'
        } else if (estado.statusIdentificacao === 'inequivoca' && estado.alvoConfirmadoNoModo) {
          presenca = 'presente'
          motivo = 'identificador_confirmado_no_modo_do_grupo'
        } else if (estado.statusIdentificacao === 'ausente' && estado.listaComparavelNoModo) {
          presenca = 'ausente'
          motivo = 'sem_correspondencia_na_lista_comparavel'
        } else {
          motivo = 'evidencia_insuficiente'
        }
      }
    }
  } catch (erro) {
    motivo = motivoFalha ?? 'falha_consulta'
    codigoWhatsApp = resumirErroInclusao(erro).codigo_whatsapp
    if (erro instanceof ErroResolucaoIdentidade) detalheResolucao = erro.codigo
  } finally {
    clearTimeout(timer)
    sock.ev.off('connection.update', conexao)
    aberto = false
    try { sock.end(undefined) } catch { motivo = 'falha_encerramento'; presenca = 'inconclusiva' }

    let atual
    do {
      atual = pendencias
      await atual
    } while (atual !== pendencias)
    sock.ev.off('creds.update', salvarCredenciais)
    signal?.removeEventListener('abort', interromper)
  }

  if (falhouPersistencia) return evidencia('inconclusiva', 'falha_persistencia')
  if (interrupcao) return evidencia('inconclusiva', interrupcao)
  return evidencia(presenca, motivo)
}

async function main() {
  const { default: makeWASocket, useMultiFileAuthState } = await import('@whiskeysockets/baileys')
  const { default: pino } = await import('pino')
  const env = process.env
  const controller = new AbortController()
  const interromper = () => controller.abort()
  process.on('SIGINT', interromper)
  let liberarSessao
  try {
    const resultado = await diagnosticarPresenca({
      grupo: env.WA_DIAGNOSTICO_GRUPO_ID,
      aluno: env.WA_DIAGNOSTICO_ALUNO_ID,
      operacao: env.WA_DIAGNOSTICO_OPERACAO_ID,
      telefone: env.WA_DIAGNOSTICO_TELEFONE,
      pasta: env.WA_AUTH_DIR,
      autorizado: env.WA_DIAGNOSTICO_AUTORIZO_LEITURA === 'SIM'
    }, {
      async carregarSessao(pasta) {
        liberarSessao = await bloquearSessao(pasta)
        const sessao = await useMultiFileAuthState(pasta)
        const autorizado = normalizarTelefone(env.WA_CONTA_AUTORIZADA)
        if (!autorizado || normalizarTelefone(sessao.state?.creds?.me?.id) !== autorizado) throw new Error('Sessao nao autorizada')
        return sessao
      },
      criarSocket: auth => makeWASocket({
        auth,
        logger: pino({ level: 'silent' }),
        printQRInTerminal: false,
        markOnlineOnConnect: false,
        syncFullHistory: false,
        defaultQueryTimeoutMs: 5000
      }),
      signal: controller.signal
    })
    console.log(JSON.stringify(resultado))
    process.exitCode = controller.signal.aborted ? 130 : resultado.consulta_conclusiva ? 0 : 2
  } finally {
    process.off('SIGINT', interromper)
    await liberarSessao?.()
  }
}

if (process.argv[1] && import.meta.url === pathToFileURL(resolve(process.argv[1])).href) {
  await main().catch(() => {
    console.log(JSON.stringify({
      versao: 1,
      presenca: 'inconclusiva',
      motivo: 'falha_interna',
      consulta_conclusiva: false,
      membro_encontrado: null
    }))
    process.exitCode = 2
  })
}
