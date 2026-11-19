import test from 'node:test'
import assert from 'node:assert/strict'
import { createSimulatedGroupCreationAdapter } from '../src/adaptadorWhatsAppSimulado.js'
import { createSimulatedGroupAdapter } from '../src/adaptadorParticipantesSimulado.js'

test('criacao simulada valida primeiro aluno e confirma metadados', async () => {
  const adapter = createSimulatedGroupCreationAdapter()
  const aluno = '5581999990001@s.whatsapp.net'
  await adapter.validarDisponibilidade()
  const grupo = await adapter.criarGrupo('Turma de teste', [aluno])
  assert.match(grupo.id, /@g\.us$/)
  const metadata = await adapter.consultarGrupo(grupo.id)
  assert.equal(metadata.subject, 'Turma de teste')
  assert.deepEqual(metadata.participants, [{ id: aluno }])
  await assert.rejects(adapter.criarGrupo('Outro', [aluno]))
})

test('adaptador simulado inclui e remove preservando contrato do worker', async () => {
  const adapter = createSimulatedGroupAdapter()
  const grupo = '120363123456789@g.us'
  const aluno = '5581999990001@s.whatsapp.net'
  let estado = await adapter.consultarGrupo(grupo, aluno)
  assert.equal(estado.statusIdentificacao, 'ausente')
  let chamada = 0
  const retorno = await adapter.adicionarParticipante(grupo, aluno, { onMutationStart: () => chamada++ })
  assert.equal(chamada, 1)
  assert.equal(retorno[0].status, 200)
  estado = await adapter.consultarGrupo(grupo, aluno)
  assert.equal(estado.statusIdentificacao, 'inequivoca')
  assert.equal(estado.encontrados.length, 1)
  await adapter.removerParticipante(grupo, aluno, { onMutationStart: () => chamada++ })
  assert.equal(chamada, 2)
  estado = await adapter.consultarGrupo(grupo, aluno)
  assert.equal(estado.statusIdentificacao, 'ausente')
})

test('adaptador de participantes simula membro inicial do grupo', async () => {
  const adapter = createSimulatedGroupAdapter({ initialParticipants: ['81999990001'] })
  const estado = await adapter.consultarGrupo('120363123456789@g.us', '5581999990001')
  assert.equal(estado.alvoAindaPresente, true)
})
