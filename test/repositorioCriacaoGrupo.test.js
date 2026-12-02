import test from 'node:test'
import assert from 'node:assert/strict'
import { createSupabaseGroupCreationRepository } from '../src/repositorioCriacaoGrupo.js'

const workerId = '00000000-0000-4000-8000-000000000011'
const turmaId = '00000000-0000-4000-8000-000000000010'
const operacaoId = '00000000-0000-4000-8000-000000000012'
const leaseToken = '00000000-0000-4000-8000-000000000013'
const alunoId = '00000000-0000-4000-8000-000000000014'
const grupoJid = '120363000000000001@g.us'
const telefone = '5581999990000'
const participanteJid = '5581999990000@s.whatsapp.net'

function criarSupabaseMock() {
  const chamadasRpc = []
  const chamadasQuery = []
  const respostas = new Map([
    ['reservar_criacao_grupo_whatsapp', { data: [{ status: 'reserva_adquirida', operacao_id: operacaoId, lease_token: leaseToken, primeiro_aluno_id: alunoId, telefone, nome_grupo: 'Curso - Turma 1' }], error: null }],
    ['validar_primeiro_aluno_criacao_grupo_whatsapp', { data: [{ aluno_id: alunoId, telefone, jid: participanteJid }], error: null }],
    ['marcar_inicio_criacao_grupo_whatsapp', { data: true, error: null }],
    ['registrar_grupo_criado_whatsapp', { data: true, error: null }],
    ['confirmar_criacao_grupo_whatsapp', { data: '00000000-0000-4000-8000-000000000015', error: null }],
    ['marcar_falha_criacao_grupo_whatsapp', { data: true, error: null }],
    ['marcar_indeterminada_criacao_grupo_whatsapp', { data: true, error: null }]
  ])
  const supabase = {
    rpc: async (nome, parametros) => { chamadasRpc.push({ nome, parametros }); return respostas.get(nome) ?? { data: null, error: null } },
    from: tabela => {
      const query = {
        select(valor) { chamadasQuery.push(['select', valor]); return this },
        eq(campo, valor) { chamadasQuery.push(['eq', campo, valor]); return this },
        limit(valor) { chamadasQuery.push(['limit', valor]); return this },
        async maybeSingle() { chamadasQuery.push(['maybeSingle']); return { data: null, error: null } }
      }
      chamadasQuery.push(['from', tabela])
      return query
    }
  }
  return { supabase, chamadasRpc, chamadasQuery }
}

test('repositorio consulta grupo e respeita o contrato de todas as RPCs', async () => {
  const { supabase, chamadasRpc, chamadasQuery } = criarSupabaseMock()
  const repositorio = createSupabaseGroupCreationRepository({ supabase, workerId })
  assert.equal(await repositorio.buscarGrupoDaTurma(turmaId), null)
  assert.deepEqual(chamadasRpc.shift(), {
    nome: 'consultar_grupo_turma_worker', parametros: { p_turma_id: turmaId, p_worker_id: workerId }
  })
  assert.deepEqual(chamadasQuery, [])
  const reserva = await repositorio.reservarCriacao({ turmaId })
  assert.equal(reserva.adquirida, true)
  assert.equal(reserva.operacaoId, operacaoId)
  assert.equal(reserva.leaseToken, leaseToken)
  assert.equal(reserva.primeiroParticipanteJid, participanteJid)
  assert.equal(reserva.nomeGrupo, 'Curso - Turma 1')
  const elegibilidade = await repositorio.validarPrimeiroParticipante({ operacaoId, leaseToken, primeiroParticipanteJid: participanteJid })
  assert.deepEqual(elegibilidade, { valido: true, alunoId, telefone, jid: participanteJid })
  assert.equal(await repositorio.marcarInicio({ operacaoId, leaseToken }), true)
  assert.equal(await repositorio.registrarGrupoCriado({ operacaoId, leaseToken, grupoJid }), true)
  assert.equal(await repositorio.confirmarCriacao({ operacaoId, leaseToken, resultado: { consulta_conclusiva: true } }), true)
  assert.equal(await repositorio.marcarFalha({ operacaoId, leaseToken, motivo: 'falha simulada' }), true)
  assert.equal(await repositorio.marcarIndeterminada({ operacaoId, leaseToken, motivo: 'timeout simulado', grupoJid }), true)
  assert.deepEqual(chamadasRpc.map(item => item.nome), [
    'reservar_criacao_grupo_whatsapp', 'validar_primeiro_aluno_criacao_grupo_whatsapp',
    'marcar_inicio_criacao_grupo_whatsapp', 'registrar_grupo_criado_whatsapp',
    'confirmar_criacao_grupo_whatsapp', 'marcar_falha_criacao_grupo_whatsapp',
    'marcar_indeterminada_criacao_grupo_whatsapp'
  ])
  assert.deepEqual(chamadasRpc[0].parametros, { p_turma_id: turmaId, p_worker_id: workerId, p_lease_segundos: 240 })
  assert.deepEqual(chamadasRpc[1].parametros, { p_operacao_id: operacaoId, p_worker_id: workerId, p_lease_token: leaseToken })
  assert.equal(chamadasRpc[3].parametros.p_whatsapp_group_jid, grupoJid)
  assert.deepEqual(chamadasRpc[4].parametros.p_resultado, { consulta_conclusiva: true })
  assert.equal(chamadasRpc[6].parametros.p_whatsapp_group_jid, grupoJid)
})

test('repositorio reconhece grupo existente sem reservar outra criacao', async () => {
  const { supabase } = criarSupabaseMock()
  supabase.rpc = async () => ({ data: [{ status: 'grupo_existente', whatsapp_group_jid: grupoJid }], error: null })
  const repositorio = createSupabaseGroupCreationRepository({ supabase, workerId })
  const resultado = await repositorio.reservarCriacao({ turmaId })
  assert.equal(resultado.adquirida, false)
  assert.equal(resultado.grupoExistente.whatsapp_group_id, grupoJid)
})

test('repositorio propaga erros retornados pelo Supabase', async () => {
  const { supabase } = criarSupabaseMock()
  supabase.rpc = async () => ({ data: null, error: { message: 'RPC inexistente' } })
  const repositorio = createSupabaseGroupCreationRepository({ supabase, workerId })
  await assert.rejects(repositorio.reservarCriacao({ turmaId }), /Falha ao reservar criacao do grupo: RPC inexistente/)
})
test('repositorio usa RPCs multiplas somente quando solicitado e preserva estado indeterminado', async () => {
  const chamadas = []
  const participantes = [{ aluno_id: alunoId, jid: participanteJid }]
  const repositorio = createSupabaseGroupCreationRepository({
    workerId,
    supabase: {
      async rpc(nome, parametros) {
        chamadas.push({ nome, parametros })
        const data = chamadas.length === 1
          ? { status: 'reserva_adquirida', operacao_id: operacaoId, lease_token: leaseToken, participantes }
          : 'indeterminada'
        return { data, error: null }
      }
    }
  })
  const reserva = await repositorio.reservarCriacao({ turmaId, maxParticipantes: 5 })
  assert.deepEqual(reserva.participantes, participantes)
  const resultado = { grupo_jid: grupoJid, participantes: [{ aluno_id: alunoId, status: 'inconclusivo' }] }
  assert.equal(await repositorio.confirmarCriacao({
    operacaoId, leaseToken, multipla: true, resultado
  }), 'indeterminada')
  assert.deepEqual(chamadas, [
    {
      nome: 'reservar_criacao_grupo_whatsapp_multipla',
      parametros: { p_turma_id: turmaId, p_worker_id: workerId, p_lease_segundos: 240, p_max_participantes: 5 }
    },
    {
      nome: 'confirmar_criacao_grupo_whatsapp_multipla',
      parametros: { p_operacao_id: operacaoId, p_worker_id: workerId, p_lease_token: leaseToken, p_resultado: resultado }
    }
  ])
})

test('reservas individual e multipla nao dependem de token em resposta processando', async () => {
  for (const maxParticipantes of [1, 5]) {
    const reserva = { status: 'processando', operacao_id: operacaoId, lease_token: null }
    const repositorio = createSupabaseGroupCreationRepository({
      workerId,
      supabase: {
        async rpc() {
          return { data: maxParticipantes === 1 ? [reserva] : reserva, error: null }
        }
      }
    })
    assert.deepEqual(await repositorio.reservarCriacao({ turmaId, maxParticipantes }), {
      adquirida: false, status: 'processando', operacaoId
    })
  }
})
