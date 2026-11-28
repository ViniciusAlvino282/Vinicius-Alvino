
import assert from 'node:assert/strict'
import { test } from 'node:test'
import { recuperarCriacaoGrupo } from '../src/recuperarCriacaoGrupo.js'

test('journal aponta para grupo renomeado e recupera identidade antes de autorizar', async () => {
  const op = { id: 'op', turma_id: 'turma', nome_grupo: 'Curso', conta_criacao: '491760000000@s.whatsapp.net',
    referencia_criacao: '7K4M9X2P8D6R3N5T', nome_enviado: 'Curso [MG-7K4M9X2P8D6R3N5T]',
    chamada_externa_iniciada_em: '2026-11-26T12:00:00Z', status: 'indeterminada' }
  const primeiro = '491770000000@s.whatsapp.net'
  const ultimo = '491780000000@s.whatsapp.net'
  const registro = { operacaoId: op.id, turmaId: op.turma_id, conta: op.conta_criacao,
    referencia: op.referencia_criacao, nome: op.nome_enviado, jid: '12345@g.us' }
  const chamadas = []
  const supabase = {
    from(tabela) {
      const query = {
        select: () => query, eq: () => query,
        single: async () => ({ data: op }),
        order: async () => ({ data: [{ aluno_id: 'primeiro', jid_planejado: primeiro },
          { aluno_id: 'ultimo', jid_planejado: ultimo }] })
      }
      assert.ok(['operacoes_criacao_grupo_whatsapp','participantes_criacao_grupo_whatsapp'].includes(tabela))
      return query
    },
    async rpc(nome, args) {
      chamadas.push(nome)
      if (nome === 'recuperar_jid_criacao_whatsapp') {
        assert.equal(args.p_journal, registro)
        return { data: 'jid_recuperado' }
      }
      assert.equal(nome, 'reconciliar_criacao_grupo_whatsapp_multipla')
      assert.deepEqual(args.p_resultado.participantes.map(p => p.status), ['ausente','presente'])
      return { data: 'confirmado' }
    }
  }
  let admin
  const adapter = {
    contaCriacao: () => op.conta_criacao,
    async consultarGrupo(jid) {
      assert.equal(jid, registro.jid)
      return { id: jid, subject: 'Renomeado', addressingMode: 'pn', size: 2,
        participants: [{ id: ultimo }, { id: op.conta_criacao, admin: 'admin' }] }
    },
    identificarAdministrador: () => admin ? { jid: op.conta_criacao, papel: 'admin' } : null,
    groupCreate() { assert.fail('mutacao externa durante recuperacao') }
  }
  const contexto = { supabase, adapter, journal: { ler: async () => registro },
    operacaoId: op.id, ambiente: 'SIMULACAO', executorId: 'executor' }
  assert.deepEqual(await recuperarCriacaoGrupo(contexto), { decisao: 'jid_recuperado', reconciliacao: null })
  admin = true
  assert.deepEqual(await recuperarCriacaoGrupo(contexto), { decisao: 'jid_recuperado', reconciliacao: 'confirmado' })
  assert.deepEqual(chamadas, ['recuperar_jid_criacao_whatsapp','recuperar_jid_criacao_whatsapp',
    'reconciliar_criacao_grupo_whatsapp_multipla'])
})
