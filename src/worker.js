
import { randomUUID, createHash } from 'node:crypto'
import { criarJournalNotificacao } from './journalNotificacao.js'
import { autenticarWorkerOperacional, encerrarClienteWorkerOperacional } from './autenticacaoWorkerOperacional.js'
import { entre, dormir } from './util.js'
import { pathToFileURL } from 'node:url'
import { executarNotificacoesIntegracao } from './notificacoesIntegracao.js'
import { executarWorkerIntegracaoCli } from './workerIntegracaoCli.js'
import { createBaileysGroupCreationAdapter } from './baileysCriacaoGrupo.js'
import { normalizarJid } from './baileysGrupos.js'
export { executarNotificacoesIntegracao } from './notificacoesIntegracao.js'

const entradaDireta = Boolean(process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href)

const env = process.env
const mode = (env.WORKER_MODE || '').trim().toUpperCase()

const limit = Number.parseInt(env.WORKER_LIMIT || '20', 10)
const pollMs = Number.parseInt(env.WORKER_INTERVALO_SEG || '60', 10) * 1000
const delayMin = Number.parseInt(env.ENVIO_DELAY_MIN_MS || '8000', 10)
const delayMax = Number.parseInt(env.ENVIO_DELAY_MAX_MS || '20000', 10)
const tetoDiario = Number.parseInt(env.ENVIO_TETO_DIARIO || '100', 10)

const workerId = mode === 'PRODUCAO' ? env.WORKER_OPERACIONAL_ID : randomUUID()

const TIPOS_PERMITIDOS = new Set([
  'acesso_proximo_vencimento',
  'acesso_vencido',
  'renovacao_confirmada',
  'mensagem_manual',
  'comunicado_turma'
])

function sair(msg) {
  console.error(`[BLOQUEADO] ${msg}`)
  process.exit(1)
}

if (entradaDireta) {
  if (!['SIMULACAO', 'INTEGRACAO', 'PRODUCAO'].includes(mode)) {
    sair('WORKER_MODE deve ser SIMULACAO, INTEGRACAO ou PRODUCAO.')
  }

  if (!Number.isInteger(limit) || limit < 1 || limit > 100) {
    sair('WORKER_LIMIT deve ser de 1 a 100.')
  }

  if (!(pollMs >= 5000)) {
    sair('WORKER_INTERVALO_SEG deve ser >= 5.')
  }

  if (!(delayMin >= 3000 && delayMax >= delayMin)) {
    sair('Intervalo de envio invalido.')
  }

  if (!Number.isInteger(tetoDiario) || tetoDiario < 1) {
    sair('ENVIO_TETO_DIARIO invalido.')
  }
}

let supabase = null
let wa = null
let journal = null

let encerrando = false
let acordar = null

function esperar(ms) {
  return new Promise(resolve => {
    const timer = setTimeout(() => {
      if (acordar === despertar) acordar = null
      resolve()
    }, ms)

    const despertar = () => {
      clearTimeout(timer)
      if (acordar === despertar) acordar = null
      resolve()
    }

    acordar = despertar
  })
}

function encerrar() {
  if (encerrando) return

  encerrando = true
  console.log('[INFO] Encerramento do worker de notificações solicitado.')
  acordar?.()
}

if (entradaDireta && mode!=='INTEGRACAO') {
  process.on('SIGINT', encerrar)
  process.on('SIGTERM', encerrar)
}

// Contador em memoria, no fuso de Recife.
// O teto persistente no banco sera uma melhoria posterior.
let diaAtual = ''
let enviadosHoje = 0

function contadorDoDia() {
  const hoje = new Date().toLocaleDateString('sv-SE', {
    timeZone: 'America/Recife'
  })

  if (hoje !== diaAtual) {
    diaAtual = hoje
    enviadosHoje = 0
  }

  return enviadosHoje
}

async function executarRpc(nome, parametros) {
  const { data, error } = await supabase.rpc(nome, parametros)

  if (error) throw error

  return data
}

async function registrarFalha(n, motivo, esperaSeg = 300) {
  try {
    const data = await executarRpc('marcar_notificacao_com_falha', {
      p_notificacao_id: n.notificacao_id,
      p_erro: motivo,
      p_aguardar_segundos: esperaSeg,
      p_worker_id: workerId,
      p_lease_token: n.lease_token
    })

    if (data !== true) {
      console.error('Falha nao registrada: lease perdido ou notificacao alterada.', n.notificacao_id)
      return false
    }

    return true
  } catch {
    console.error('Erro ao registrar falha da notificacao.', n.notificacao_id)
    return false
  }
}

async function registrarIndeterminada(n, motivo) {
  try {
    const data = await executarRpc('marcar_notificacao_indeterminada', {
      p_notificacao_id: n.notificacao_id,
      p_erro: motivo,
      p_worker_id: workerId,
      p_lease_token: n.lease_token
    })

    if (data !== true) {
      console.error(
        'CRITICO: nao foi possivel confirmar o status indeterminado.',
        n.notificacao_id
      )
      return false
    }

    console.error(
      'ATENCAO: resultado indeterminado. Nao reenviar automaticamente.',
      n.notificacao_id
    )

    return true
  } catch {
    console.error(
      'CRITICO: erro ao registrar resultado indeterminado.',
      n.notificacao_id
    )
    return false
  }
}

async function resolverDestinatario(n) {
  if (n.tipo === 'comunicado_turma') {
    if (n.aluno_id !== null || n.telefone !== null || !n.grupo_id) {
      throw new Error('Comunicado coletivo com destinatário incompatível.')
    }
    const destino = await executarRpc('consultar_destino_comunicado', {
      p_notificacao_id: n.notificacao_id, p_worker_id: workerId, p_lease_token: n.lease_token
    })
    if (destino?.tipo !== 'GRUPO' || !/^[0-9]+(?:-[0-9]+)?@g\.us$/.test(destino.jid)) {
      throw new Error('Grupo vinculado à turma indisponível ou sem autorização.')
    }
    const grupos = createBaileysGroupCreationAdapter(wa)
    const metadata = await grupos.consultarGrupo(destino.jid)
    if (!grupos.identificarAdministrador(metadata)) {
      throw new Error('Conta administradora do grupo não confirmada.')
    }
    return destino.jid
  }
  let digitos = String(n.telefone ?? '').replace(/\D/g, '')

  if (!digitos) throw new Error('Telefone vazio')

  if (digitos.length <= 11) {
    digitos = `55${digitos}`
  }

  const sock = wa.socket()
  const [resultado] = await sock.onWhatsApp(digitos)

  const jid = normalizarJid(resultado?.jid)
  if (!resultado?.exists || !(jid?.endsWith('@s.whatsapp.net') || jid?.endsWith('@lid'))) {
    throw new Error('Numero sem WhatsApp')
  }

  return jid
}

async function iniciarEnvio(n) {
  const data = await executarRpc('reservar_envio_notificacao', {
    p_notificacao_id: n.notificacao_id,
    p_worker_id: workerId,
    p_lease_token: n.lease_token
  })

  return data
}

async function persistirEvidenciaJournal(n, registro) {
  const verificado = await journal.ler(registro.tentativaId, registro.fase)
  if (!verificado || JSON.stringify(verificado) !== JSON.stringify(registro)) throw new Error('Journal divergente')
  const id = await executarRpc('registrar_evidencia_journal_notificacao', {
    p_tentativa_id:verificado.tentativaId,p_worker_id:workerId,p_lease_token:n.lease_token,
    p_message_id:verificado.messageId,p_fase:verificado.fase,
    p_digest:createHash('sha256').update(JSON.stringify(verificado)).digest('hex'),
    p_observado_em:verificado.observadoEm
  })
  if (typeof id !== 'string' || !/^[0-9a-f-]{36}$/.test(id)) throw new Error('Evidencia nao persistida')
}

async function marcarEnviada(n, idExterno) {
  const data = await executarRpc('marcar_notificacao_enviada', {
    p_notificacao_id: n.notificacao_id,
    p_id_externo: idExterno,
    p_worker_id: workerId,
    p_lease_token: n.lease_token
  })

  return data === true
}

async function processarNotificacao(n) {
  const coletivo = n.tipo === 'comunicado_turma'
  const rotulo = `#${n.notificacao_id} ${coletivo ? 'GRUPO' : 'INDIVIDUAL'} — ${n.tipo}`

  if (!TIPOS_PERMITIDOS.has(n.tipo)) {
    console.error(`[BLOQUEADO] Tipo de notificação incompatível com o envio WhatsApp. ${rotulo}.`)
    await registrarFalha(n, 'Tipo nao permitido para envio WhatsApp.', 86400)
    return
  }

  // Esta etapa apenas consulta o destinatario.
  // Ainda nao existe tentativa de envio da mensagem.
  let jid

  try {
    jid = await resolverDestinatario(n)
    if (env.MAGIKA_NOTIFICACAO_ALVO && !coletivo && jid !== env.MAGIKA_NOTIFICACAO_PN) {
      throw new Error('Destinatário diverge da identidade previamente confirmada.')
    }
  } catch {
    console.error(`[BLOQUEADO] Destinatário indisponível, incompatível ou sem autorização. ${rotulo}.`)
    await registrarFalha(n, 'Falha ao resolver destinatario antes do envio.')
    return
  }

  // Impede o inicio de um envio durante o encerramento.
  if (encerrando) {
    await registrarFalha(
      n,
      'Worker encerrado antes do inicio do envio.',
      60
    )
    return
  }

  // O banco precisa confirmar o inicio antes de qualquer envio.
  let iniciado

  try {
    iniciado = await iniciarEnvio(n)
  } catch {
    console.error(`[ERRO] O banco não confirmou a reserva de envio. ${rotulo}.`)
    return
  }

  if (!iniciado) {
    console.error(`[BLOQUEADO] Reserva de envio indisponível ou expirada. ${rotulo}.`)
    return
  }

  // A reserva retornada pertence exclusivamente ao marcador que acabou de confirmar.
  const reserva = iniciado
  let preparacao
  try {
    if (reserva.notificacaoId !== n.notificacao_id || reserva.workerId !== workerId ||
        reserva.sessaoId !== env.WORKER_SESSAO_ID) throw new Error('Reserva divergente')
    if (coletivo ? (reserva.destinatarioTipo !== 'GRUPO' || reserva.destinoJid !== jid) :
      reserva.destinatarioTipo === 'GRUPO') throw new Error('Destino diverge da reserva.')
    preparacao = await journal.gravar({...reserva, fase:'preparada', observadoEm:new Date().toISOString()})
    await persistirEvidenciaJournal(n, preparacao)
  } catch {
    await registrarIndeterminada(n, 'Preparacao do journal indisponivel; transporte nao iniciado por este processo.')
    return
  }
  if (encerrando) {
    await registrarIndeterminada(n, 'Encerramento apos marcador; manter quarentena.')
    return
  }

  // Contabiliza conservadoramente a tentativa externa.
  enviadosHoje++

  let resultado

  try {
    const sock = wa.socket()
    const opcoes = { messageId: preparacao.messageId }
    if (coletivo) {
      const [ack, retorno] = await Promise.all([
        sock.waitForMessage(preparacao.messageId, 15000),
        sock.sendMessage(jid, { text: n.mensagem }, opcoes)
      ])
      if (ack?.tag !== 'ack' || ack.attrs?.class !== 'message' || ack.attrs?.error ||
          ack.attrs?.from !== jid || ack.attrs?.id !== preparacao.messageId ||
          retorno?.key?.id !== preparacao.messageId || retorno?.key?.remoteJid !== jid) {
        throw new Error('Aceite coletivo não confirmado pelo servidor.')
      }
      resultado = retorno
    } else {
      resultado = await sock.sendMessage(jid, { text: n.mensagem }, opcoes)
    }
  } catch {
    // A chamada externa foi iniciada.
    // Nao sabemos com certeza se o WhatsApp aceitou a mensagem.
    await registrarIndeterminada(
      n,
      'Erro durante o envio pelo WhatsApp.'
    )
    return
  }

  const idExterno = resultado?.key?.id

  if (idExterno !== preparacao.messageId || (coletivo && resultado?.key?.remoteJid !== jid)) {
    await registrarIndeterminada(
      n,
      'Retorno local sem identificador correspondente a reserva.'
    )
    return
  }

  try {
    const retorno = await journal.gravar({...reserva, fase:'retorno_local', observadoEm:new Date().toISOString()})
    if (coletivo) {
      const aceito = await executarRpc('registrar_aceite_comunicado', {
        p_notificacao_id: n.notificacao_id, p_worker_id: workerId,
        p_lease_token: n.lease_token, p_referencia: idExterno
      })
      if (aceito !== true) throw new Error('O banco recusou a evidência de aceite.')
    }
    await persistirEvidenciaJournal(n, retorno)
    const marcada = await marcarEnviada(n, idExterno)

    if (!marcada) {
      await registrarIndeterminada(
        n,
        'Retorno local correlacionado, mas o banco nao confirmou a transicao para enviada.'
      )
      return
    }
  } catch {
    await registrarIndeterminada(
      n,
      'Retorno local registrado, mas houve erro ao persistir evidencias ou atualizar o banco.'
    )
    return
  }

  console.log(
    `[SUCESSO] ${coletivo ? 'Aceite do servidor confirmado' : 'Retorno local de envio confirmado'} e registrado no banco. ${rotulo}. ${enviadosHoje}/${tetoDiario} tentativas hoje. Entrega e leitura não verificadas.`
  )
}

async function ciclo() {
  if (!wa.isOpen()) {
    console.log('WhatsApp offline, aguardando reconexao...')
    return
  }

  if (contadorDoDia() >= tetoDiario) {
    console.log(`Teto diario (${tetoDiario}) atingido. Retomo amanha.`)
    return
  }

  let processadas = 0

  // Reivindica uma notificacao por vez.
  // Evita que mensagens aguardando intervalo aleatorio percam o lease.
  while (
    !encerrando &&
    processadas < limit &&
    contadorDoDia() < tetoDiario
  ) {
    const data = env.MAGIKA_COMUNICADO_ALVO
      ? await executarRpc('reivindicar_comunicado_turma', {
        p_notificacao_id: env.MAGIKA_COMUNICADO_ALVO, p_worker_id: workerId, p_lease_segundos: 600
      })
      : await executarRpc('reivindicar_notificacoes', {
      p_limite: 1,
      p_worker_id: workerId,
      p_lease_segundos: 600
    })

    if (!data?.length) break

    const n = data[0]
    if (env.MAGIKA_COMUNICADO_ALVO && (n.notificacao_id !== env.MAGIKA_COMUNICADO_ALVO || n.tipo !== 'comunicado_turma')) {
      throw new Error('Comunicado reivindicado diverge da autorização.')
    }
    if (env.MAGIKA_NOTIFICACAO_ALVO && n.notificacao_id !== env.MAGIKA_NOTIFICACAO_ALVO) {
      throw new Error('Notificação reivindicada diverge do alvo autorizado.')
    }
    processadas++

    if (encerrando) {
      await registrarFalha(n, 'Worker encerrado antes do processamento.', 60)
      break
    }

    await processarNotificacao(n)

    if (
      !encerrando &&
      processadas < limit &&
      contadorDoDia() < tetoDiario
    ) {
      await dormir(entre(delayMin, delayMax))
    }
  }
}

async function main() {
  if (mode==='INTEGRACAO') {
    await executarWorkerIntegracaoCli(executarNotificacoesIntegracao,env,{limite:limit})
    return
  }
  console.log(`[INFO] Magika CRM | ${mode} | Notificações WhatsApp | Envio de texto`)
  console.log(`Identificador do worker: ${workerId}`)

  if (mode === 'SIMULACAO') {
    console.log('[SIMULACAO] Nenhuma conexao WhatsApp ou consulta a fila sera realizada.')

    while (!encerrando) {
      await esperar(pollMs)
    }

    process.exit(0)
  }

  if (env.WORKER_CONFIRMA_PRODUCAO !== 'SIM') {
    sair('PRODUCAO bloqueada: defina WORKER_CONFIRMA_PRODUCAO=SIM.')
  }
  journal = await criarJournalNotificacao({diretorio:env.WA_NOTIFICACAO_JOURNAL_DIR,
    diretorioAuth:env.WA_AUTH_DIR, ambiente:'PRODUCAO', chave:env.WA_NOTIFICACAO_JOURNAL_HMAC})
  supabase = await autenticarWorkerOperacional(env, 'notificacao')
  if (encerrando) {
    await encerrarClienteWorkerOperacional(supabase)
    return
  }
  const { createWhatsApp } = await import('./whatsapp.js')
  wa = createWhatsApp({
    onLoggedOut: () => {
      console.error('Worker encerrado: reautentique o WhatsApp.')
      process.exit(1)
    }
  })
  wa.start()

  // Aguarda a primeira conexao sem bloquear o encerramento.
  const cicloUnico = env.MAGIKA_NOTIFICACAO_ALVO || env.MAGIKA_COMUNICADO_ALVO
  if (cicloUnico) await wa.waitOpen(120000)
  while (!encerrando && !wa.isOpen()) {
    await esperar(1000)
  }

  while (!encerrando) {
    try {
      await ciclo()
    } catch {
      console.error('Erro no ciclo de notificacoes.')
    }

    if (cicloUnico) break
    if (!encerrando) {
      await esperar(wa.isOpen() ? pollMs : 1000)
    }
  }

  await Promise.allSettled([wa.stop(), encerrarClienteWorkerOperacional(supabase)])
  process.exit(0)
}

if (entradaDireta) {
  main().catch(() => {
    console.error('Erro fatal no worker de notificacoes.')
    process.exit(1)
  })
}
