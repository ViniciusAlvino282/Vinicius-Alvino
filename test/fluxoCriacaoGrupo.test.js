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
    buscar: 0, reservar: 0, validar: 0, inicio: 0,
    registrarGrupo: 0, confirmar: 0, falha: 0, indeterminada: 0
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
        operacaoId: 'operacao-mock-001',
        leaseToken: 'lease-mock-001',
        primeiroParticipanteJid: participanteJid
      }
    },
    async validarPrimeiroParticipante() {
      chamadas.validar++
      return overrides.primeiroParticipanteElegivel === false
        ? { valido: false }
        : { valido: true, alunoId: 'aluno-mock-001', jid: participanteJid }
    },
    async marcarInicio() {
      chamadas.inicio++
      return overrides.inicioRegistrado ?? true
    },
    async registrarGrupoCriado() {
      chamadas.registrarGrupo++
      return overrides.grupoRegistrado ?? true
    },
    async confirmarCriacao() {
      chamadas.confirmar++
      return overrides.confirmacao ?? true
    },
    async marcarFalha() {
      chamadas.falha++
      return overrides.falhaRegistrada ?? true
    },
    async marcarIndeterminada() {
      chamadas.indeterminada++
      return overrides.indeterminadaRegistrada ?? true
    }
  }
}

function criarAdapter(overrides = {}) {
  const chamadas = { validar: 0, criar: 0, consultar: 0 }
  return {
    chamadas,
    async validarDisponibilidade() {
      chamadas.validar++
      if (overrides.erroDisponibilidade) throw new Error(overrides.erroDisponibilidade)
      return true
    },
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

async function executar(overrides = {}) {
  const repositorio = criarRepositorio(overrides.repositorio)
  const adapter = criarAdapter(overrides.adapter)
  const resultado = await executarCriacaoGrupo({
    turmaId,
    nomeGrupo,
    adapter,
    repositorio
  })
  return { resultado, repositorio, adapter }
}

test('cria grupo com primeiro aluno e confirma somente apos consulta', async () => {
  const { resultado, repositorio, adapter } = await executar()
  assert.equal(resultado.status, 'confirmado')
  assert.equal(resultado.grupoJid, grupoJid)
  assert.equal(resultado.primeiroParticipanteConfirmado, true)
  assert.equal(adapter.chamadas.criar, 1)
  assert.equal(adapter.chamadas.consultar, 1)
  assert.equal(repositorio.chamadas.validar, 1)
  assert.equal(repositorio.chamadas.inicio, 1)
  assert.equal(repositorio.chamadas.registrarGrupo, 1)
  assert.equal(repositorio.chamadas.confirmar, 1)
})

test('reutiliza grupo ja vinculado e nao cria outro', async () => {
  const { resultado, adapter, repositorio } = await executar({
    repositorio: { grupoExistente: { whatsapp_group_id: grupoJid } }
  })
  assert.equal(resultado.status, 'grupo_existente')
  assert.equal(adapter.chamadas.criar, 0)
  assert.equal(repositorio.chamadas.reservar, 0)
})

test('nao cria grupo quando outra execucao possui a reserva', async () => {
  const { resultado, adapter } = await executar({
    repositorio: { reserva: { adquirida: false, status: 'processando' } }
  })
  assert.equal(resultado.status, 'processando')
  assert.equal(adapter.chamadas.criar, 0)
})

test('aguarda quando nao existe aluno elegivel', async () => {
  const { resultado, adapter } = await executar({
    repositorio: { reserva: { adquirida: false, status: 'aguardando_aluno' } }
  })
  assert.equal(resultado.status, 'aguardando_aluno')
  assert.equal(adapter.chamadas.criar, 0)
})

test('nao cria se primeiro aluno perder elegibilidade antes da chamada externa', async () => {
  const { resultado, repositorio, adapter } = await executar({
    repositorio: { primeiroParticipanteElegivel: false }
  })
  assert.equal(resultado.status, 'falha')
  assert.equal(adapter.chamadas.criar, 0)
  assert.equal(repositorio.chamadas.falha, 1)
  assert.equal(repositorio.chamadas.indeterminada, 0)
})

test('nao inicia chamada externa se banco nao confirmar o inicio', async () => {
  const { resultado, repositorio, adapter } = await executar({
    repositorio: { inicioRegistrado: false }
  })
  assert.equal(resultado.status, 'falha')
  assert.equal(adapter.chamadas.criar, 0)
  assert.equal(repositorio.chamadas.falha, 1)
})

test('marca indeterminada se groupCreate falhar apos iniciar chamada externa', async () => {
  const { resultado, repositorio } = await executar({
    adapter: { erroCriacao: 'timeout simulado' }
  })
  assert.equal(resultado.status, 'indeterminada')
  assert.equal(repositorio.chamadas.indeterminada, 1)
  assert.equal(repositorio.chamadas.falha, 0)
})

test('nao trata criacao como indeterminada se banco nao persistir o estado', async () => {
  await assert.rejects(
    executar({
      adapter: { erroCriacao: 'timeout simulado' },
      repositorio: { indeterminadaRegistrada: false }
    }),
    /banco nao confirmou o registro/
  )
})

test('nao retorna falha se banco nao persistir o estado anterior a chamada externa', async () => {
  await assert.rejects(
    executar({
      repositorio: {
        primeiroParticipanteElegivel: false,
        falhaRegistrada: false
      }
    }),
    /banco nao confirmou a atualizacao/
  )
})

test('marca indeterminada se consulta nao comprovar o primeiro participante', async () => {
  const { resultado, repositorio } = await executar({
    adapter: { metadata: { id: grupoJid, subject: nomeGrupo, participants: [] } }
  })
  assert.equal(resultado.status, 'indeterminada')
  assert.equal(repositorio.chamadas.indeterminada, 1)
  assert.equal(repositorio.chamadas.confirmar, 0)
})

test('marca indeterminada se banco nao registrar o JID criado', async () => {
  const { resultado, repositorio } = await executar({
    repositorio: { grupoRegistrado: false }
  })
  assert.equal(resultado.status, 'indeterminada')
  assert.equal(repositorio.chamadas.indeterminada, 1)
})

test('adaptador Baileys exige participante inicial e valida disponibilidade', async () => {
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
  const wa = { isOpen: () => true, socket: () => socket }
  const adapter = createBaileysGroupCreationAdapter(wa)

  assert.equal(await adapter.validarDisponibilidade(), true)
  await assert.rejects(adapter.criarGrupo(nomeGrupo, []), /ao menos um participante inicial/)
  const criado = await adapter.criarGrupo(nomeGrupo, [participanteJid])
  const consultado = await adapter.consultarGrupo(criado.id)

  assert.equal(consultado.id, grupoJid)
  assert.deepEqual(chamadas, [{ subject: nomeGrupo, participantes: [participanteJid] }])
})
