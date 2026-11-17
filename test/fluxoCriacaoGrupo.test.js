import test from 'node:test'
import assert from 'node:assert/strict'
import { executarCriacaoGrupo } from '../src/fluxoCriacaoGrupo.js'
import { createBaileysGroupCreationAdapter } from '../src/baileysCriacaoGrupo.js'

const turmaId = 'turma-mock-001'
const nomeGrupo = 'Curso de Guerrilha Urbana - Turma 1'
const participanteJid = '5581999990000@s.whatsapp.net'
const grupoJid = '120363000000000001@g.us'

function criarRepositorio(overrides = {}) {
  const chamadas = {
    buscar: 0,
    reservar: 0,
    confirmar: 0,
    falha: 0,
    indeterminada: 0
  }

  return {
    chamadas,
    async buscarGrupoDaTurma() {
      chamadas.buscar++
      return overrides.grupoExistente ?? null
    },
    async reservarCriacao() {
      chamadas.reservar++
      return overrides.reserva ?? {
        adquirida: true,
        operacaoId: 'operacao-mock-001'
      }
    },
    async validarPrimeiroParticipante() {\n      return overrides.primeiroParticipanteElegivel === false\n        ? { valido: false }\n        : { valido: true, alunoId: 'aluno-mock-001', jid: participanteJid }\n    },\n    async marcarInicio() { return true },\n    async registrarGrupoCriado() { return true },\n    async confirmarCriacao() {
      chamadas.confirmar++
      return overrides.confirmacao ?? true
    },
    async marcarFalha() {
      chamadas.falha++
    },
    async marcarIndeterminada() {
      chamadas.indeterminada++
    }
  }
}

function criarAdapter(overrides = {}) {
  const chamadas = {
    criar: 0,
    consultar: 0
  }

  return {
    chamadas,
    async validarDisponibilidade() { return true },
    async criarGrupo(_nome, _participantes, options) {
      chamadas.criar++
      options?.onMutationStart?.()
      if (overrides.erroCriacao) throw new Error(overrides.erroCriacao)
      return overrides.criacao ?? { id: grupoJid, subject: nomeGrupo }
    },
    async consultarGrupo(id) {
      chamadas.consultar++
      if (overrides.erroConsulta) throw new Error(overrides.erroConsulta)
      return overrides.metadata ?? {
        id,
        subject: nomeGrupo,
        participants: [{ id: participanteJid }]
      }
    }
  }
}

test('cria o grupo e confirma o primeiro participante antes de persistir', async () => {
  const repositorio = criarRepositorio()
  const adapter = criarAdapter()

  const resultado = await executarCriacaoGrupo({
    turmaId,
    nomeGrupo,
    primeiroParticipanteJid: participanteJid,
    adapter,
    repositorio
  })

  assert.equal(resultado.status, 'confirmado')
  assert.equal(resultado.grupoJid, grupoJid)
  assert.equal(resultado.primeiroParticipanteConfirmado, true)
  assert.equal(adapter.chamadas.criar, 1)
  assert.equal(adapter.chamadas.consultar, 1)
  assert.equal(repositorio.chamadas.confirmar, 1)
  assert.equal(repositorio.chamadas.indeterminada, 0)
})

test('reutiliza grupo já vinculado e não cria outro', async () => {
  const repositorio = criarRepositorio({
    grupoExistente: { whatsapp_group_id: grupoJid }
  })
  const adapter = criarAdapter()

  const resultado = await executarCriacaoGrupo({
    turmaId,
    nomeGrupo,
    primeiroParticipanteJid: participanteJid,
    adapter,
    repositorio
  })

  assert.equal(resultado.status, 'grupo_existente')
  assert.equal(resultado.criado, false)
  assert.equal(adapter.chamadas.criar, 0)
  assert.equal(repositorio.chamadas.reservar, 0)
})

test('não cria grupo quando outra execução possui a reserva', async () => {
  const repositorio = criarRepositorio({
    reserva: { adquirida: false }
  })
  const adapter = criarAdapter()

  const resultado = await executarCriacaoGrupo({
    turmaId,
    nomeGrupo,
    primeiroParticipanteJid: participanteJid,
    adapter,
    repositorio
  })

  assert.equal(resultado.status, 'reserva_indisponivel')
  assert.equal(adapter.chamadas.criar, 0)
})

test('marca como indeterminada se o grupo foi criado mas o participante não foi comprovado', async () => {
  const repositorio = criarRepositorio()
  const adapter = criarAdapter({
    metadata: {
      id: grupoJid,
      subject: nomeGrupo,
      participants: []
    }
  })

  const resultado = await executarCriacaoGrupo({
    turmaId,
    nomeGrupo,
    primeiroParticipanteJid: participanteJid,
    adapter,
    repositorio
  })

  assert.equal(resultado.status, 'indeterminada')
  assert.equal(repositorio.chamadas.indeterminada, 1)
  assert.equal(repositorio.chamadas.falha, 0)
  assert.equal(repositorio.chamadas.confirmar, 0)
})

test('marca como indeterminada quando groupCreate falha após iniciar chamada externa', async () => {
  const repositorio = criarRepositorio()
  const adapter = criarAdapter({ erroCriacao: 'timeout simulado' })

  const resultado = await executarCriacaoGrupo({
    turmaId,
    nomeGrupo,
    primeiroParticipanteJid: participanteJid,
    adapter,
    repositorio
  })

  assert.equal(resultado.status, 'indeterminada')
  assert.equal(repositorio.chamadas.indeterminada, 1)
  assert.equal(repositorio.chamadas.falha, 0)
})

test('marca como falha quando a chamada externa nem chegou a começar', async () => {
  const repositorio = criarRepositorio()
  const adapter = {
    async criarGrupo() {
      throw new Error('validação local falhou')
    },
    async consultarGrupo() {
      throw new Error('não deveria consultar')
    }
  }

  const resultado = await executarCriacaoGrupo({
    turmaId,
    nomeGrupo,
    primeiroParticipanteJid: participanteJid,
    adapter,
    repositorio
  })

  assert.equal(resultado.status, 'falha')
  assert.equal(repositorio.chamadas.falha, 1)
  assert.equal(repositorio.chamadas.indeterminada, 0)
})

test('adaptador Baileys chama groupCreate com o primeiro aluno', async () => {
  const chamadas = []
  const metadata = {
    id: grupoJid,
    subject: nomeGrupo,
    participants: [{ id: participanteJid }]
  }
  const socket = {
    async groupCreate(subject, participantes) {
      chamadas.push({ subject, participantes })
      return { id: grupoJid, subject }
    },
    async groupMetadata(id) {
      assert.equal(id, grupoJid)
      return metadata
    }
  }
  const wa = {
    isOpen: () => true,
    socket: () => socket
  }
  const adapter = createBaileysGroupCreationAdapter(wa)
  let chamadaIniciada = false

  const criado = await adapter.criarGrupo(
    nomeGrupo,
    [participanteJid],
    { onMutationStart: () => { chamadaIniciada = true } }
  )
  const consultado = await adapter.consultarGrupo(criado.id)

  assert.equal(chamadaIniciada, true)
  assert.deepEqual(chamadas, [{
    subject: nomeGrupo,
    participantes: [participanteJid]
  }])
  assert.equal(consultado.id, grupoJid)
})

test('adaptador bloqueia criação sem participante inicial', async () => {
  const wa = {
    isOpen: () => true,
    socket: () => ({
      async groupCreate() {
        assert.fail('groupCreate não deveria ser chamado')
      }
    })
  }
  const adapter = createBaileysGroupCreationAdapter(wa)

  await assert.rejects(
    adapter.criarGrupo(nomeGrupo, []),
    /ao menos um participante inicial/
  )
})


test('revalida a elegibilidade do primeiro aluno antes da chamada externa', async () => {
  const repositorio = criarRepositorio({ primeiroParticipanteElegivel: false })
  const adapter = criarAdapter()

  const resultado = await executarCriacaoGrupo({
    turmaId,
    nomeGrupo,
    primeiroParticipanteJid: participanteJid,
    adapter,
    repositorio
  })

  assert.equal(resultado.status, 'falha')
  assert.equal(adapter.chamadas.criar, 0)
  assert.equal(repositorio.chamadas.falha, 1)
  assert.equal(repositorio.chamadas.indeterminada, 0)
})
