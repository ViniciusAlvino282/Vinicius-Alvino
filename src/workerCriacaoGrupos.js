import { LIMITE_LOTE_WHATSAPP } from './limitesGrupoWhatsApp.js'
import { autenticarWorkerOperacional, clienteRpcWorkerOperacional, encerrarClienteWorkerOperacional } from './autenticacaoWorkerOperacional.js'
import { randomUUID } from 'node:crypto'
import { isAbsolute } from 'node:path'
import { executarCriacaoGrupo } from './fluxoCriacaoGrupo.js'
import { pathToFileURL } from 'node:url'
import { executarCriacaoIntegracao } from './workersIntegracao.js'
import { executarWorkerIntegracaoCli } from './workerIntegracaoCli.js'
export { executarCriacaoIntegracao, recuperarCriacaoIntegracao } from './workersIntegracao.js'

const entradaDireta = Boolean(process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href)

const modo = (process.env.WORKER_CRIACAO_MODE || 'SIMULACAO')
  .trim()
  .toUpperCase()

const turmaId = (process.env.WORKER_CRIACAO_TURMA_ID || '').trim()
const workerId = modo === 'PRODUCAO' ? process.env.WORKER_OPERACIONAL_ID : randomUUID()

class ErroConfiguracao extends Error {}

function lerMaxParticipantes() {
  const max = Number(process.env.WORKER_CRIACAO_MAX_PARTICIPANTES ?? (modo === 'PRODUCAO' ? LIMITE_LOTE_WHATSAPP : 1))
  if (!Number.isInteger(max) || max < 1 || max > LIMITE_LOTE_WHATSAPP) {
    throw new ErroConfiguracao(`WORKER_CRIACAO_MAX_PARTICIPANTES deve ser um inteiro de 1 a ${LIMITE_LOTE_WHATSAPP}.`)
  }
  return max
}

function exigirUuid(valor, campo) {
  if (!/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(valor || '')) {
    throw new ErroConfiguracao(`${campo} precisa ser um UUID valido.`)
  }
}

function criarRepositorioSimulado(maxParticipantes) {
  const participantes = Array.from({ length: maxParticipantes }, (_, i) => ({
    aluno_id: `00000000-0000-4000-8000-${String(i + 3).padStart(12, '0')}`,
    jid: `55819999900${String(i).padStart(2, '0')}@s.whatsapp.net`
  }))
  const participanteJid = '5581999990000@s.whatsapp.net'
  return {
    async buscarGrupoDaTurma() {
      return null
    },
    async reservarCriacao() {
      return {
        adquirida: true,
        operacaoId: '00000000-0000-4000-8000-000000000001',
        leaseToken: '00000000-0000-4000-8000-000000000002',
        primeiroAlunoId: '00000000-0000-4000-8000-000000000003',
        primeiroParticipanteJid: participanteJid,
        participantes,
        nomeGrupo: 'Curso demonstrativo - Turma simulada'
      }
    },
    async validarPrimeiroParticipante() {
      return {
        valido: true,
        alunoId: '00000000-0000-4000-8000-000000000003',
        jid: participanteJid
      }
    },
    async marcarInicio() { return true },
    async registrarGrupoCriado() { return true },
    async confirmarCriacao({ multipla }) { return multipla ? 'confirmado' : true },
    async marcarFalha() { return true },
    async marcarIndeterminada() { return true }
  }
}

function criarAdapterSimulado() {
  const grupoJid = '120363000000000001@g.us'
  let participantesIniciais = []
  let nomeGrupo

  return {
    identificarAdministrador() { return { jid: '5581999999999@s.whatsapp.net', papel: 'admin' } },
    async resolverParticipantesIniciais(participantes) { return participantes },
    async validarDisponibilidade() {
      return true
    },
    async criarGrupo(subject, participantes) {
      nomeGrupo = subject
      participantesIniciais = participantes
      console.log('[MOCK] groupCreate chamado:', {
        subject,
        quantidadeParticipantesIniciais: participantes.length
      })
      return { id: grupoJid, subject }
    },
    async consultarGrupo(id) {
      console.log('[MOCK] groupMetadata consultado')
      return {
        id,
        subject: nomeGrupo,
        addressingMode: 'pn',
        size: participantesIniciais.length,
        participants: participantesIniciais.map(id => ({ id }))
      }
    }
  }
}

async function executarSimulacao(maxParticipantes) {
  console.log('WORKER DE CRIACAO DE GRUPOS - SIMULACAO')
  console.log('Supabase remoto: nao utilizado')
  console.log('WhatsApp/Baileys: nao iniciado')
  console.log('Dados: exclusivamente mocks')

  const resultado = await executarCriacaoGrupo({
    turmaId: turmaId || '00000000-0000-4000-8000-000000000010',
    nomeGrupo: 'Curso demonstrativo - Turma simulada',
    maxParticipantes,
    adapter: criarAdapterSimulado(),
    repositorio: criarRepositorioSimulado(maxParticipantes)
  })

  console.log('Resultado simulado:', JSON.stringify(resultado, null, 2))
  if (!['confirmado', 'grupo_existente', 'aguardando_aluno'].includes(resultado.status)) {
    process.exitCode = 1
  }
}

async function executarProducao(maxParticipantes) {
  exigirUuid(turmaId, 'WORKER_CRIACAO_TURMA_ID')

  if (
    process.env.WORKER_CRIACAO_CONFIRMA_WHATSAPP !== 'SIM' ||
    process.env.WORKER_CONFIRMA_PRODUCAO !== 'SIM' ||
    !(
    process.env.WA_DEDICADO_CONFIRMADO === 'SIM' ||
    process.env.WA_PESSOAL_AUTORIZADO === 'SIM'
  )
  ) {
    throw new ErroConfiguracao(
      'Execucao bloqueada. Exija confirmacao explicita e uma sessao WhatsApp autorizada.'
    )
  }

  const authDir = (process.env.WA_AUTH_DIR || '').trim()
  if (!authDir || !isAbsolute(authDir) || authDir === './auth_info_baileys') {
    throw new ErroConfiguracao(
      'WA_AUTH_DIR deve apontar para uma pasta absoluta da sessao autorizada.'
    )
  }

  const [{ createWhatsApp }, { createBaileysGroupCreationAdapter }, { createSupabaseGroupCreationRepository }] =
    await Promise.all([import('./whatsapp.js'), import('./baileysCriacaoGrupo.js'), import('./repositorioCriacaoGrupo.js')])
  const supabase = clienteRpcWorkerOperacional(await autenticarWorkerOperacional(process.env, 'criacao'), workerId)
  const repositorio = createSupabaseGroupCreationRepository({ supabase, workerId })
  const wa = createWhatsApp()
  const adapter = createBaileysGroupCreationAdapter(wa)
  const { criarCorrelacaoOperacional } = await import('./correlacaoCriacaoGrupo.js')
  const correlacao = criarCorrelacaoOperacional({ supabase, workerId, ambiente: 'PRODUCAO', adapter })
  const encerrar = () => wa.stop().catch(() => { process.exitCode = 1 })
  process.once('SIGINT', encerrar)
  process.once('SIGTERM', encerrar)

  console.log('WORKER DE CRIACAO DE GRUPOS - PRODUCAO')
  console.log('Turma:', turmaId)
  console.log('A criacao sera limitada a uma reserva desta turma.')

  try {
    wa.start()
    await wa.waitOpen(120000)

    const resultado = await executarCriacaoGrupo({
      turmaId,
      nomeGrupo: process.env.WORKER_CRIACAO_NOME_GRUPO || undefined,
      maxParticipantes,
      adapter,
      correlacao,
      repositorio
    })

    console.log('Resultado:', JSON.stringify(resultado, null, 2))
    if (resultado.status === 'indeterminada') process.exitCode = 2
    else if (!['confirmado', 'grupo_existente', 'aguardando_aluno'].includes(resultado.status)) {
      process.exitCode = 1
    }
  } finally {
    process.off('SIGINT', encerrar)
    process.off('SIGTERM', encerrar)
    await Promise.allSettled([wa.stop(), encerrarClienteWorkerOperacional(supabase)])
  }
}

async function main() {
  if (!['SIMULACAO', 'INTEGRACAO', 'PRODUCAO'].includes(modo)) {
    throw new ErroConfiguracao('WORKER_CRIACAO_MODE deve ser SIMULACAO, INTEGRACAO ou PRODUCAO.')
  }

  if (modo === 'INTEGRACAO') {
    await executarWorkerIntegracaoCli(executarCriacaoIntegracao,process.env,{turmaId,maxParticipantes:lerMaxParticipantes()})
    return
  }

  console.log('Worker ID:', workerId)

  if (modo === 'SIMULACAO') {
    await executarSimulacao(lerMaxParticipantes())
    return
  }

  await executarProducao(lerMaxParticipantes())
}

if (entradaDireta) {
  main().catch(erro => {
    console.error(erro instanceof ErroConfiguracao
      ? erro.message
      : 'Erro no worker de criacao de grupos. Consulte o estado operacional.')
    process.exitCode = 1
  })
}
