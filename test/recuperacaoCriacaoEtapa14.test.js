import assert from 'node:assert/strict'
import { randomBytes, randomUUID } from 'node:crypto'
import { mkdtemp, rm } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { test } from 'node:test'
import { criarJournalCriacao, gerarReferenciaCriacao, comporNomeCriacao } from '../src/journalCriacaoGrupo.js'
import { criarAdaptadorWhatsAppSimulado } from '../src/whatsappSimuladoPersistente.js'

test('Etapa 14: recupera criacao sem resposta e reabre journal sem criar outro grupo', async () => {
  const diretorio = await mkdtemp(join(tmpdir(), 'magika-etapa14-'))
  try {
    const execucaoId = randomUUID(), namespaceId = randomUUID(), operacaoId = randomUUID()
    const conta = '15550000001@s.whatsapp.net'
    const referencia = gerarReferenciaCriacao()
    const efeito = { execucaoId, namespaceId, operacaoId, conta, referencia,
      turmaId: randomUUID(), eventoId: randomUUID(), jid: 'mg-int-' + operacaoId + '@g.us',
      nome: comporNomeCriacao('Fixture', referencia), recebidoEm: new Date().toISOString() }
    const config = { diretorio, ambiente: 'INTEGRACAO', chave: randomBytes(32).toString('hex'), namespaceId, execucaoId }
    let criacoes = 0, persistido = null
    const transporte = { async criar() { criacoes++; persistido = efeito; throw new Error('Resposta perdida') } }
    const localizarEfeito = async (execucao, operacao) => {
      assert.deepEqual([execucao, operacao], [execucaoId, operacaoId])
      return persistido
    }
    const abrir = () => criarAdaptadorWhatsAppSimulado({ execucaoId, conta, transporte, localizarEfeito, journal: criarJournalCriacao(config) })
    await assert.rejects(abrir().criarGrupo(efeito.nome, [], { operacaoId }), /Resposta perdida/)
    assert.equal(await criarJournalCriacao(config).ler(operacaoId), null)
    assert.deepEqual(await abrir().recuperarEfeito(operacaoId), efeito)
    assert.equal((await criarJournalCriacao(config).ler(operacaoId)).eventoId, efeito.eventoId)
    assert.deepEqual(await abrir().recuperarEfeito(operacaoId), efeito)
    assert.equal(criacoes, 1)
    persistido = { ...efeito, eventoId: randomUUID() }
    await assert.rejects(abrir().recuperarEfeito(operacaoId), /Journal divergente/)
    assert.equal((await criarJournalCriacao(config).ler(operacaoId)).eventoId, efeito.eventoId)
    persistido = null
    await assert.rejects(abrir().recuperarEfeito(operacaoId), /indisponível/)
    assert.equal(criacoes, 1)
  } finally {
    await rm(diretorio, { recursive: true, force: true })
  }
})
