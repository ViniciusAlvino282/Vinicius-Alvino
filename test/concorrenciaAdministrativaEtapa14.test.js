import assert from 'node:assert/strict'
import { test } from 'node:test'
import pg from 'pg'

const url = process.env.MAGIKA_CONCORRENCIA_DATABASE_URL
const autorizado = process.env.MAGIKA_CONCORRENCIA_DESCARTAVEL === 'SIM'
test('RPC administrativa recusa administrador rebaixado enquanto aguarda lock', {skip: !url || !autorizado, timeout: 30000}, async () => {
  const u = new URL(url)
  assert.ok(['localhost','127.0.0.1','[::1]'].includes(u.hostname))
  assert.match(u.pathname,/^\/magika_concorrencia_[a-z0-9_]+$/)
  const ids = ['MAGIKA_FIXTURE_ADMIN_A','MAGIKA_FIXTURE_ADMIN_B','MAGIKA_FIXTURE_OPERADOR'].map(k => process.env[k])
  for (const id of ids) assert.match(id ?? '', /^[0-9a-f-]{36}$/i)
  assert.equal(new Set(ids).size,3)
  const [adminA,adminB,alvo] = ids
  const a = new pg.Client({connectionString:url,statement_timeout:8000})
  const b = new pg.Client({connectionString:url,statement_timeout:8000})
  const identidade = (c,id) => c.query("select set_config('request.jwt.claims',json_build_object('sub',$1::text,'role','authenticated')::text,true)",[id])
  try {
    await a.connect(); await b.connect()
    const {rows} = await a.query('select usuario_id,perfil,ativo from magika_private.usuarios_perfis where usuario_id=any($1::uuid[])',[ids])
    assert.equal(rows.length,3)
    assert.ok(rows.some(r=>r.usuario_id===adminA && r.perfil==='operador' && r.ativo))
    assert.ok(rows.some(r=>r.usuario_id===adminB && r.perfil==='administrador' && r.ativo))
    assert.ok(rows.some(r=>r.usuario_id===alvo && r.perfil==='operador' && r.ativo))
    for(const [isolamento,recusa] of [['read committed','42501'],['repeatable read','40001']]) {
      await a.query('begin isolation level read committed')
      await a.query('select pg_advisory_xact_lock(991027011)')
      await a.query("UPDATE magika_private.usuarios_perfis SET perfil='operador' WHERE usuario_id=$1",[adminB])
      await a.query("UPDATE magika_private.usuarios_perfis SET perfil='administrador' WHERE usuario_id=$1",[adminA])
      await b.query('begin isolation level '+isolamento)
      await identidade(b,adminB)
      const tentativa = b.query("select public.crm_atualizar_usuario_acesso($1,'administrador',true,'Fixture tentativa concorrente')",[alvo]).then(()=>null,e=>e)
      try {
        let espera=false
        for(let i=0;i<100;i++){
          const r=await a.query('select $1::int=any(pg_blocking_pids($2::int)) as espera',[a.processID,b.processID])
          if(r.rows[0].espera){espera=true;break}
          await new Promise(r=>setTimeout(r,30))
        }
        assert.ok(espera)
      } finally { await a.query('commit') }
      const erro=await tentativa
      assert.equal(erro?.code,recusa)
      await b.query('rollback')
      const r=await a.query('select perfil from magika_private.usuarios_perfis where usuario_id=$1',[alvo])
      assert.equal(r.rows[0].perfil,'operador')
      await a.query("update magika_private.usuarios_perfis set perfil='operador' where usuario_id=$1",[adminA])
      await a.query("update magika_private.usuarios_perfis set perfil='administrador' where usuario_id=$1",[adminB])
    }
  } finally {await Promise.allSettled([a.end(),b.end()])}
})
