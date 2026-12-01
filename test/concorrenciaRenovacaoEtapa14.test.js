import assert from 'node:assert/strict'
import { randomUUID } from 'node:crypto'
import { test } from 'node:test'
import pg from 'pg'

const url = process.env.MAGIKA_CONCORRENCIA_DATABASE_URL
const autorizado = process.env.MAGIKA_CONCORRENCIA_DESCARTAVEL === 'SIM'

test('Etapa 14: renovacao e inicio de remocao em duas sessoes reais', { skip: !url || !autorizado, timeout: 60000 }, async () => {
  const destino = new URL(url)
  assert.ok(['127.0.0.1', 'localhost', '[::1]'].includes(destino.hostname))
  assert.match(destino.pathname, /^\/magika_concorrencia_[a-z0-9_]+$/)
  const a = new pg.Client({ connectionString: url, statement_timeout: 8000, connectionTimeoutMillis: 3000 })
  const b = new pg.Client({ connectionString: url, statement_timeout: 8000, connectionTimeoutMillis: 3000 })
  const grupo = 'a9000000-0000-4000-8000-000000000003'
  const produto = 'a9000000-0000-4000-8000-000000000031'
  const pn = '558191000001@s.whatsapp.net'
  const worker = randomUUID()
  const query = async (c, sql, params = []) => (await c.query(sql, params)).rows
  const fase = async (c, op, token, nome) => (await query(c,
    'select public.transicionar_mutacao_whatsapp($1,$2,$3,$4,$5) as ok',
    [op, worker, token, nome, pn]))[0].ok
  try {
    await a.connect()
    await b.connect()
    assert.notEqual(a.processID, b.processID)
    for (const renovacaoPrimeiro of [true, false]) {
      const aluno = randomUUID()
      await a.query('begin')
      await a.query("insert into public.alunos(id,nome,telefone) values($1,'Fixture concorrencia Etapa14','+558191000001')", [aluno])
      await a.query("insert into public.participacoes_grupo(aluno_id,grupo_id,status) values($1,$2,'remocao_pendente')", [aluno, grupo])
      const [{id: op}] = await query(a, "insert into public.operacoes_grupo_whatsapp(aluno_id,grupo_id,acao,status) values($1,$2,'remover','pendente') returning id", [aluno, grupo])
      const [{lease_token: token}] = await query(a, 'select * from public.reivindicar_remocao_especifica_grupo_whatsapp($1,$2,180)', [worker, op])
      assert.equal(await fase(a, op, token, 'autorizar'), true)
      await a.query('commit')
      const renovar = c => query(c, "select pagamento_id from public.registrar_renovacao_acesso($1,$2,$3,'manual',$4,'aprovado')", [aluno, grupo, produto, 'AUD-CONC-'+aluno])
      await a.query('begin')
      if (renovacaoPrimeiro) await renovar(a)
      else assert.equal(await fase(a, op, token, 'iniciar'), true)
      const concorrente = (renovacaoPrimeiro ? fase(b, op, token, 'iniciar') : renovar(b))
        .then(value => ({value}), error => ({error}))
      try {
        let bloqueado = false
        for (let i = 0; i < 100; i++) {
          const [{espera}] = await query(a, 'select $1::int = any(pg_blocking_pids($2::int)) as espera', [a.processID, b.processID])
          if (espera) { bloqueado = true; break }
          await new Promise(resolve => setTimeout(resolve, 30))
        }
        assert.equal(bloqueado, true, 'Segunda sessao deve aguardar a primeira')
      } finally {
        await a.query('commit')
      }
      const resultado = await concorrente
      if (resultado.error) throw resultado.error
      if (renovacaoPrimeiro) assert.equal(resultado.value, false)
      const [estado] = await query(a, 'select status,mutacao_inicio_em,mutacao_revogada_em,mutacao_pagamento_conflitante from public.operacoes_grupo_whatsapp where id=$1', [op])
      assert.ok(estado.mutacao_pagamento_conflitante)
      if (renovacaoPrimeiro) {
        assert.equal(estado.status, 'cancelada')
        assert.ok(estado.mutacao_revogada_em)
        assert.equal(estado.mutacao_inicio_em, null)
      } else {
        assert.equal(estado.status, 'processando')
        assert.ok(estado.mutacao_inicio_em)
        assert.equal(estado.mutacao_revogada_em, null)
      }
      const [pagamento] = await query(a, 'select status from public.pagamentos where id=$1', [estado.mutacao_pagamento_conflitante])
      assert.equal(pagamento.status, 'aprovado')
    }
  } finally {
    await Promise.allSettled([a.end(), b.end()])
  }
})
