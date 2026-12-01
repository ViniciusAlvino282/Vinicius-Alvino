import assert from 'node:assert/strict'
import { randomBytes, randomUUID } from 'node:crypto'
import { once } from 'node:events'
import { test } from 'node:test'
import { executarMutacaoIntegracao, confirmarWorkerIntegracao } from '../src/workersIntegracao.js'
import { criarCredenciaisTransporte, criarServidorWhatsAppSimulado, criarTransporteWhatsAppSimulado } from '../src/transporteWhatsAppSimulado.js'

for (const tipo of ['inclusao', 'remocao']) {
  test('Etapa 14: ' + tipo + ' com resposta perdida e nova instancia do worker', async () => {
    const execucaoId = randomUUID(), operacaoId = randomUUID(), titularId = randomUUID()
    const lease = randomUUID(), eventoId = randomUUID(), observacaoId = randomUUID()
    const grupo = 'mg-int-' + randomUUID() + '@g.us'
    const token = randomBytes(32).toString('hex')
    const credenciais = criarCredenciaisTransporte({ execucaoId, titularId, token, expiraEm: Date.now() + 60000 })
    const estado = { status: 'pendente', efeitos: 0, fases: [], logins: 0 }
    const presenca = tipo === 'inclusao' ? 'presente' : 'ausente'
    const ambiente = { INTEGRACAO_CONFIRMADA: 'SIM', INTEGRACAO_ORIGEM_AUTORIZADA: 'http://127.0.0.1:54321', SUPABASE_URL: 'http://127.0.0.1:54321', SUPABASE_PUBLISHABLE_KEY: 'sb_publishable_fixture', INTEGRACAO_AUTH_EMAIL: 'fixture@example.invalid', INTEGRACAO_AUTH_PASSWORD: 'fixture' }
    const carregar = async () => () => ({
      auth: { signInWithPassword: async () => { estado.logins++; return { data: { session: {}, user: { id: titularId } } } }, signOut: async () => ({}) },
      rpc: async (nome, p) => {
        assert.equal(p.p_execucao_id, execucaoId)
        if (nome === 'verificar_execucao_integracao') return { data: true }
        assert.equal(p.p_operacao_id, operacaoId)
        if (nome === 'reivindicar_' + tipo + '_integracao') {
          if (estado.status !== 'pendente') return { data: [] }
          estado.status = 'processando'
          estado.worker = p.p_worker_id
          return { data: [{ operacao_id: operacaoId, lease_token: lease, grupo_jid: grupo, aluno_telefone: '+5500000000000' }] }
        }
        if (nome === 'reconciliar_' + tipo + '_integracao') {
          assert.equal(p.p_observacao_id, observacaoId)
          assert.equal(estado.efeitos, 1)
          estado.status = 'concluida'
          return { data: true }
        }
        assert.equal(p.p_worker_id, estado.worker)
        assert.equal(p.p_lease_token, lease)
        if (nome === 'transicionar_' + tipo + '_integracao') { estado.fases.push(p.p_fase); return { data: true } }
        if (nome === 'finalizar_' + tipo + '_integracao') { estado.status = p.p_status; return { data: true } }
        throw new Error('RPC inesperada: ' + nome)
      }
    })
    const servidor = criarServidorWhatsAppSimulado({ credenciais, autoridade: {
      consultar: async () => ({ id: grupo }),
      alterar: async () => { estado.efeitos++; credenciais.revogar(); return { eventoId } },
      observar: async () => ({ eventoId, observacaoId, presenca })
    } })
    servidor.listen(0, '127.0.0.1')
    await once(servidor, 'listening')
    try {
      const porta = servidor.address().port
      const opcoes = { ambiente, execucaoId, operacaoId, transporte: { porta, token } }
      assert.equal((await executarMutacaoIntegracao(tipo, opcoes, carregar)).status, 'indeterminada')
      assert.deepEqual(estado.fases, ['autorizar', 'iniciar'])
      assert.equal(estado.efeitos, 1)
      const novoToken = randomBytes(32).toString('hex')
      credenciais.rotacionar(novoToken, Date.now() + 60000)
      assert.equal((await executarMutacaoIntegracao(tipo, { ...opcoes, transporte: { porta, token: novoToken } }, carregar)).status, 'sem_operacao')
      const prova = await criarTransporteWhatsAppSimulado({ porta, token: novoToken }).observar(execucaoId, operacaoId)
      assert.equal(prova.presenca, presenca)
      assert.equal(await confirmarWorkerIntegracao(tipo, { ambiente, execucaoId, operacaoId, observacaoId: prova.observacaoId }, carregar), true)
      assert.equal(estado.status, 'concluida')
      assert.equal(estado.efeitos, 1)
      assert.equal(estado.logins, 3)
    } finally {
      servidor.closeAllConnections()
      await new Promise(resolve => servidor.close(resolve))
    }
  })
}
