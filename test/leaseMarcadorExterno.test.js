import test from 'node:test'
import assert from 'node:assert/strict'
import { createSimulatedGroupAdapter } from '../src/adaptadorParticipantesSimulado.js'

const grupo = '120363099999999999@g.us'
const aluno = '5581999990001@s.whatsapp.net'

test('inclusao aguarda marcador persistido antes da mutacao externa', async () => {
  const adapter = createSimulatedGroupAdapter()
  let liberar
  const pendente = new Promise(resolve => { liberar = resolve })
  let iniciou = false
  const inclusao = adapter.adicionarParticipante(grupo, aluno, {
    onMutationStart: async () => { iniciou = true; await pendente }
  })
  assert.equal(iniciou, true)
  assert.equal((await adapter.consultarGrupo(grupo, aluno)).alvoAindaPresente, false)
  liberar()
  await inclusao
  assert.equal((await adapter.consultarGrupo(grupo, aluno)).alvoAindaPresente, true)
})

test('inclusao nao muta quando persistencia do marcador falha', async () => {
  const adapter = createSimulatedGroupAdapter()
  await assert.rejects(
    adapter.adicionarParticipante(grupo, aluno, {
      onMutationStart: async () => { throw new Error('Lease expirado') }
    }), /Lease expirado/
  )
  assert.equal((await adapter.consultarGrupo(grupo, aluno)).alvoAindaPresente, false)
})

test('remocao nao muta quando persistencia do marcador falha', async () => {
  const adapter = createSimulatedGroupAdapter({ initialParticipants: [aluno] })
  await assert.rejects(
    adapter.removerParticipante(grupo, aluno, {
      onMutationStart: async () => { throw new Error('Token invalido') }
    }), /Token invalido/
  )
  assert.equal((await adapter.consultarGrupo(grupo, aluno)).alvoAindaPresente, true)
})

test('remocao aguarda marcador antes da mutacao', async () => {
  const adapter = createSimulatedGroupAdapter({ initialParticipants: [aluno] })
  let liberar
  const pendente = new Promise(resolve => { liberar = resolve })
  const remocao = adapter.removerParticipante(grupo, aluno, {
    onMutationStart: async () => { await pendente }
  })
  assert.equal((await adapter.consultarGrupo(grupo, aluno)).alvoAindaPresente, true)
  liberar()
  await remocao
  assert.equal((await adapter.consultarGrupo(grupo, aluno)).alvoAindaPresente, false)
})
