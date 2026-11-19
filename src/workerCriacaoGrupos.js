import { randomUUID } from 'node:crypto'
import { isAbsolute } from 'node:path'
import { executarCriacaoGrupo } from './fluxoCriacaoGrupo.js'

const modo = (process.env.WORKER_CRIACAO_MODE || 'SIMULACAO')
  .trim()
  .toUpperCase()

const turmaId = (process.env.WORKER_CRIACAO_TURMA_ID || '').trim()
const workerId = randomUUID()

function exigirUuid(valor, campo) {
  if (!/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(valor || '')) {
    throw new Error(`${campo} precisa ser um UUID valido.`)
  }
}

function criarRepositorioSimulado() {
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
    async confirmarCriacao() { return true },
    async marcarFalha() { return true },
    async marcarIndeterminada() { return true }
  }
}

function criarAdapterSimulado() {
  const grupoJid = '120363000000000001@g.us'
  const participanteJid = '5581999990000@s.whatsapp.net'

  return {
    async validarDisponibilidade() {
      return true
    },
    async criarGrupo(subject, participantes) {
      console.log('[MOCK] groupCreate chamado:', {
        subject,
        quantidadeParticipantesIniciais: participantes.length
      })
      return { id: grupoJid, subject }
    },
    async consultarGrupo(id) {
      console.log('[MOCK] groupMetadata consultado:', id)
      return {
        id,
        subject: 'Curso demonstrativo - Turma simulada',
        participants: [{ id: participanteJid }]
      }
    }
  }
}

async function executarSimulacao() {
  console.log('WORKER DE CRIACAO DE GRUPOS - SIMULACAO')
  console.log('Supabase remoto: nao utilizado')
  console.log('WhatsApp/Baileys: nao iniciado')
  console.log('Dados: exclusivamente mocks')

  const resultado = await executarCriacaoGrupo({
    turmaId: turmaId || '00000000-0000-4000-8000-000000000010',
    nomeGrupo: 'Curso demonstrativo - Turma simulada',
    adapter: criarAdapterSimulado(),
    repositorio: criarRepositorioSimulado()
  })

  console.log('Resultado simulado:', JSON.stringify(resultado, null, 2))
  if (!['confirmado', 'grupo_existente', 'aguardando_aluno'].includes(resultado.status)) {
    process.exitCode = 1
  }
}

async function executarIntegracao() {
  exigirUuid(turmaId, 'WORKER_CRIACAO_TURMA_ID')
  if (process.env.WORKER_INTEGRACAO_CONFIRMA_TURMA_TESTE !== 'SIM') {
    throw new Error('Confirme que a turma informada é exclusiva para testes.')
  }
  const supabaseUrl = process.env.SUPABASE_URL
  const supabaseKey = process.env.SUPABASE_SECRET_KEY
  if (!supabaseUrl || !supabaseKey) throw new Error('Configure SUPABASE_URL e SUPABASE_SECRET_KEY.')
  const [{ createClient }, { createSupabaseGroupCreationRepository }, { createSimulatedGroupCreationAdapter }] = await Promise.all([
    import('@supabase/supabase-js'),
    import('./repositorioCriacaoGrupo.js'),
    import('./adaptadorWhatsAppSimulado.js')
  ])
  const supabase = createClient(supabaseUrl, supabaseKey, { auth: { persistSession: false, autoRefreshToken: false } })
  const repositorio = createSupabaseGroupCreationRepository({ supabase, workerId })
  const adapter = createSimulatedGroupCreationAdapter()
  console.log('INTEGRACAO: Supabase e RPCs reais; WhatsApp simulado.')
  const resultado = await executarCriacaoGrupo({ turmaId, nomeGrupo: process.env.WORKER_CRIACAO_NOME_GRUPO || undefined, adapter, repositorio })
  console.log('Resultado:', JSON.stringify(resultado, null, 2))
  if (resultado.status === 'indeterminada') process.exitCode = 2
  else if (!['confirmado', 'grupo_existente', 'aguardando_aluno'].includes(resultado.status)) process.exitCode = 1
}

async function executarProducao() {
  exigirUuid(turmaId, 'WORKER_CRIACAO_TURMA_ID')

  if (
    process.env.WORKER_CRIACAO_CONFIRMA_WHATSAPP !== 'SIM' ||
    process.env.WORKER_CONFIRMA_PRODUCAO !== 'SIM' ||
    process.env.WA_DEDICADO_CONFIRMADO !== 'SIM'
  ) {
    throw new Error(
      'Execucao bloqueada. Exija confirmacao explicita e uma sessao WhatsApp dedicada.'
    )
  }

  const authDir = (process.env.WA_AUTH_DIR || '').trim()
  if (!authDir || !isAbsolute(authDir) || authDir === './auth_info_baileys') {
    throw new Error(
      'WA_AUTH_DIR deve apontar para uma pasta absoluta de uma sessao dedicada.'
    )
  }

  const supabaseUrl = process.env.SUPABASE_URL
  const supabaseKey = process.env.SUPABASE_SECRET_KEY
  if (!supabaseUrl || !supabaseKey) {
    throw new Error('Configure SUPABASE_URL e SUPABASE_SECRET_KEY no ambiente do worker.')
  }

  // Imports tardios: o modo de simulacao nunca carrega nem inicia o Baileys.
  const [{ createClient }, { createWhatsApp }, { createBaileysGroupCreationAdapter }, { createSupabaseGroupCreationRepository }] =
    await Promise.all([
      import('@supabase/supabase-js'),
      import('./whatsapp.js'),
      import('./baileysCriacaoGrupo.js'),
      import('./repositorioCriacaoGrupo.js')
    ])

  const supabase = createClient(supabaseUrl, supabaseKey, {
    auth: { persistSession: false, autoRefreshToken: false }
  })
  const repositorio = createSupabaseGroupCreationRepository({ supabase, workerId })
  const wa = createWhatsApp()
  const adapter = createBaileysGroupCreationAdapter(wa)

  console.log('WORKER DE CRIACAO DE GRUPOS - PRODUCAO')
  console.log('Turma:', turmaId)
  console.log('A criacao sera limitada a uma reserva desta turma.')

  try {
    wa.start()
    await wa.waitOpen(120000)

    const resultado = await executarCriacaoGrupo({
      turmaId,
      nomeGrupo: process.env.WORKER_CRIACAO_NOME_GRUPO || undefined,
      adapter,
      repositorio
    })

    console.log('Resultado:', JSON.stringify(resultado, null, 2))
    if (resultado.status === 'indeterminada') process.exitCode = 2
    else if (!['confirmado', 'grupo_existente', 'aguardando_aluno'].includes(resultado.status)) {
      process.exitCode = 1
    }
  } finally {
    wa.stop()
  }
}

async function main() {
  if (!['SIMULACAO', 'INTEGRACAO', 'PRODUCAO'].includes(modo)) {
    throw new Error('WORKER_CRIACAO_MODE deve ser SIMULACAO, INTEGRACAO ou PRODUCAO.')
  }

  console.log('Worker ID:', workerId)

  if (modo === 'SIMULACAO') {
    await executarSimulacao()
    return
  }

  if (modo === 'INTEGRACAO') {
    await executarIntegracao()
    return
  }

  await executarProducao()
}

main().catch(erro => {
  console.error('Erro no worker de criacao de grupos:', erro.message)
  process.exitCode = 1
})
