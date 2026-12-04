import test from 'node:test'
import assert from 'node:assert/strict'
import { executarCriacaoGrupo } from '../src/fluxoCriacaoGrupo.js'
import { classificarParticipantesIniciais, createBaileysGroupCreationAdapter } from '../src/baileysCriacaoGrupo.js'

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
      if (overrides.perdaInicio) throw new Error('Resposta perdida')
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
    identificarAdministrador() { return overrides.semBot ? null : { jid: '5581999999999@s.whatsapp.net', papel: 'admin' } },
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
        addressingMode: 'pn',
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
    /banco não confirmou o registro/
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
    /banco não confirmou a atualização/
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

function criacaoMultipla({ alterarLista, presentes = 5, indicesPresentes, inconclusivo = false, falhaInicio, erroCriacao, perdaConfirmacao, bot = 'admin', quantidade = 5 } = {}) {
  const lista = Array.from({ length: quantidade }, (_, i) => ({
    aluno_id: 'aluno-' + i,
    jid: (i === 0 ? '491760000000' : '55817000000' + i) + '@s.whatsapp.net'
  }))
  const chamadas = []
  const evidencias = []
  const grupo = '120363000000002222@g.us'
  const nome = 'Grupo simulado'
  const ids = lista.map((_, i) => '12345678912345' + i + '@lid')
  const sock = {
    user: { lid: '999999999999999@lid' },
    async onWhatsApp(telefone) {
      const index = lista.findIndex(p => p.jid.split('@')[0] === telefone)
      return [{ exists: true, jid: lista[index].jid, lid: ids[index] }]
    },
    async groupCreate(subject, jids) {
      chamadas.push(['criar', subject, jids])
      if (erroCriacao) throw new Error('falha simulada de criacao')
      return { id: grupo }
    },
    async groupMetadata() {
      const participantesGrupo = (indicesPresentes ? indicesPresentes.map(i => ids[i]) : ids.slice(0, presentes)).map(id => ({ id }))
      if (bot) participantesGrupo.push({ id: '999999999999999@lid', admin: bot })
      if (bot === 'duplicado') participantesGrupo.push({ id: '999999999999999@lid', admin: 'admin' })
      return { id: grupo, subject: nome, addressingMode: 'lid', participants: participantesGrupo,
        size: participantesGrupo.length + Number(inconclusivo) }
    }
  }
  const adapter = createBaileysGroupCreationAdapter({ isOpen: () => true, socket: () => sock })
  const repositorio = {
    async buscarGrupoDaTurma() { return null },
    async reservarCriacao(params) {
      assert.equal(params.maxParticipantes, Math.max(5, quantidade))
      return { adquirida: true, operacaoId: 'op', leaseToken: 'token',
        primeiroAlunoId: lista[0].aluno_id, primeiroParticipanteJid: lista[0].jid,
        nomeGrupo: nome, participantes: alterarLista ? alterarLista(lista) : lista }
    },
    async validarPrimeiroParticipante() { assert.fail('RPC do primeiro aluno chamada em modo multiplo') },
    async marcarInicio() { chamadas.push(['inicio']); return !falhaInicio },
    async registrarGrupoCriado({ grupoJid }) { chamadas.push(['jid', grupoJid]); return true },
    async confirmarCriacao({ multipla, resultado }) {
      assert.equal(multipla, true)
      if (perdaConfirmacao && evidencias.length === 0) {
        evidencias.push(...resultado.participantes)
        throw new Error('Resposta SQL perdida apos persistencia')
      }
      if (evidencias.length === 0) evidencias.push(...resultado.participantes)
      return !evidencias.some(p => p.status === 'presente') || evidencias.some(p => p.status === 'inconclusivo') ? 'indeterminada' : 'confirmado'
    },
    async marcarFalha() { chamadas.push(['falha']); return true },
    async marcarIndeterminada() { chamadas.push(['indeterminada']); return true }
  }
  return { lista, chamadas, evidencias, grupo, executar: () => executarCriacaoGrupo({
    turmaId: 'turma', maxParticipantes: Math.max(5, quantidade), adapter, repositorio
  }) }
}

for (const [rotulo, options, esperado, ausentes] of [
  ['cinco presentes', {}, 'confirmado', 0],
  ['vinte presentes', { quantidade: 20, presentes: 20 }, 'confirmado', 0],
  ['presenca parcial', { presentes: 4 }, 'confirmado', 1],
  ['primeiro ausente e demais presentes', { indicesPresentes: [1, 2, 3, 4] }, 'confirmado', 1],
  ['somente ultimo presente', { indicesPresentes: [4] }, 'confirmado', 4],
  ['presenca inconclusiva', { presentes: 4, inconclusivo: true }, 'indeterminada', 0]
]) {
  test(rotulo + ' usa uma unica mutacao e evidencias individuais', async () => {
    const ctx = criacaoMultipla(options)
    assert.equal((await ctx.executar()).status, esperado)
    assert.deepEqual(ctx.chamadas, [
      ['inicio'], ['criar', 'Grupo simulado', ctx.lista.map(p => p.jid)], ['jid', ctx.grupo]
    ])
    assert.equal(ctx.evidencias.length, ctx.lista.length)
    assert.equal(ctx.evidencias.filter(p => p.status === 'ausente').length, ausentes)
  })
}

for (const [rotulo, options] of [
  ['aluno duplicado', { alterarLista: lista => [lista[0], { ...lista[1], aluno_id: lista[0].aluno_id }] }],
  ['JID duplicado', { alterarLista: lista => [lista[0], { ...lista[1], jid: lista[0].jid }] }],
  ['revalidacao rejeitada', { falhaInicio: true }]
]) {
  test(rotulo + ' bloqueia antes de groupCreate', async () => {
    const ctx = criacaoMultipla(options)
    assert.equal((await ctx.executar()).status, 'falha')
    assert.ok(ctx.chamadas.every(([acao]) => acao !== 'criar'))
  })
}

test('erro de groupCreate multiplo exige reconciliacao e nao repete envio', async () => {
  const ctx = criacaoMultipla({ erroCriacao: true })
  assert.equal((await ctx.executar()).status, 'indeterminada')
  assert.equal(ctx.chamadas.filter(([acao]) => acao === 'criar').length, 1)
  assert.deepEqual(ctx.chamadas.at(-1), ['indeterminada'])
})

test('resposta perdida do marcador preserva operacao para reconciliacao', async () => {
  const { resultado, adapter, repositorio } = await executar({ repositorio: { perdaInicio: true } })
  assert.equal(resultado.status, 'indeterminada')
  assert.equal(adapter.chamadas.criar, 0)
  assert.equal(repositorio.chamadas.indeterminada, 1)
  assert.equal(repositorio.chamadas.falha, 0)
})

test('grupo criado sem bot administrador fica indeterminado', async () => {
  const { resultado, repositorio } = await executar({ adapter: { semBot: true } })
  assert.equal(resultado.status, 'indeterminada')
  assert.equal(repositorio.chamadas.registrarGrupo, 1)
  assert.equal(repositorio.chamadas.confirmar, 0)
})

for (const quantidade of [1, 2, 3, 4]) {
  test('reserva multipla pode retornar ' + quantidade + ' participantes', async () => {
    const ctx = criacaoMultipla({ quantidade })
    assert.equal((await ctx.executar()).status, 'confirmado')
    assert.deepEqual(ctx.chamadas.find(([acao]) => acao === 'criar')[2], ctx.lista.map(p => p.jid))
  })
}

for (const bot of [null, 'member', 'duplicado']) {
  test('bot invalido bloqueia autorizacao: ' + bot, async () => {
    const ctx = criacaoMultipla({ bot })
    assert.equal((await ctx.executar()).status, 'indeterminada')
    assert.equal(ctx.evidencias.length, 0)
  })
}

test('todos ausentes preserva grupo fisico e bloqueia autorizacao', async () => {
  const ctx = criacaoMultipla({ presentes: 0 })
  const resultado = await ctx.executar()
  assert.equal(resultado.status, 'indeterminada')
  assert.equal(resultado.grupoJid, ctx.grupo)
  assert.ok(ctx.evidencias.every(p => p.status === 'ausente'))
})

test('perda da resposta SQL repete confirmacao sem repetir groupCreate', async () => {
  const ctx = criacaoMultipla({ perdaConfirmacao: true })
  assert.equal((await ctx.executar()).status, 'confirmado')
  assert.equal(ctx.chamadas.filter(([acao]) => acao === 'criar').length, 1)
})

test('uma linha com PN de um aluno e LID de outro fica inconclusiva para ambos', () => {
  const primeiro = { aluno_id: 'a', jid: '5581999990000@s.whatsapp.net', lid: '100@lid' }
  const segundo = { aluno_id: 'b', jid: '491760000000@s.whatsapp.net', lid: '200@lid' }
  const evidencias = classificarParticipantesIniciais({
    addressingMode: 'pn', size: 1, participants: [{ id: primeiro.jid, lid: segundo.lid }]
  }, [primeiro, segundo])
  assert.deepEqual(evidencias.map(e => e.status), ['inconclusivo', 'inconclusivo'])
})

test('triagem sem JID preserva a ambiguidade e evita mutacoes', async () => {
  const entrada = {
    operacaoId: 'op', inicio: '2026-11-26T12:00:00Z', nome: nomeGrupo,
    participantes: [{ aluno_id: 'aluno', jid: participanteJid }]
  }
  const original = { id: grupoJid, subject: nomeGrupo, creation: Date.parse(entrada.inicio) / 1000,
    addressingMode: 'pn', participants: [{ id: participanteJid }], size: 1 }
  const outro = { ...original, id: '12345678999@g.us', subject: 'Renomeado' }
  let grupos = {}
  const sock = {
    async groupFetchAllParticipating() { return grupos },
    async groupMetadata(id) { return grupos[id] },
    async groupCreate() { assert.fail('triagem chamou groupCreate') }
  }
  const adapter = createBaileysGroupCreationAdapter({ isOpen: () => true, socket: () => sock })
  assert.equal((await adapter.investigarCriacaoSemJid(entrada)).motivo, 'sem_candidato_confirmado')
  grupos = { [original.id]: original }
  const unico = await adapter.investigarCriacaoSemJid(entrada)
  assert.equal(unico.estado, 'indeterminado')
  assert.equal(unico.motivo, 'sem_correlacao_determinante')
  assert.equal(unico.candidatos[0].participantes.presentes, 1)
  grupos[outro.id] = outro
  const ambiguo = await adapter.investigarCriacaoSemJid(entrada)
  assert.equal(ambiguo.motivo, 'multiplos_candidatos')
  assert.deepEqual(ambiguo.candidatos.map(c => c.jid), [original.id, outro.id])
  assert.ok(!JSON.stringify(ambiguo).includes(participanteJid))
})

test('correlacao precede marcador e journal precede tentativa de persistir JID', async t => {
  t.mock.method(console, 'error', () => {})
  for (const [falhaLocal, falhaRemota] of [[false, false], [true, false], [true, true]]) {
    const eventos = []
    const nome = nomeGrupo + ' [MG-7K4M9X2P8D6R3N5T]'
    const repositorio = criarRepositorio()
    repositorio.marcarInicio = async () => { eventos.push('marcador'); return true }
    repositorio.registrarGrupoCriado = async ({ grupoJid: jid }) => {
      assert.equal(jid, grupoJid)
      eventos.push('banco')
      return !falhaRemota
    }
    const adapter = criarAdapter({ metadata: { id: grupoJid, subject: nome,
      addressingMode: 'pn', participants: [{ id: participanteJid }] } })
    adapter.criarGrupo = async subject => {
      assert.equal(subject, nome)
      eventos.push('criar')
      return { id: grupoJid }
    }
    const correlacao = {
      async preparar() { eventos.push('referencia'); return { nome } },
      async gravar({ jid }) {
        assert.equal(jid, grupoJid)
        eventos.push('journal')
        if (falhaLocal) throw new Error('falha local simulada')
      }
    }
    const resultado = await executarCriacaoGrupo({ turmaId, nomeGrupo, adapter, repositorio, correlacao })
    assert.deepEqual(eventos, ['referencia', 'marcador', 'criar', 'journal', 'banco'])
    assert.equal(resultado.status, falhaRemota ? 'indeterminada' : 'confirmado')
  }
})
