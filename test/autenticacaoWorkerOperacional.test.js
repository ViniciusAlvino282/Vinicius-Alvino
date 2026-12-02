import assert from 'node:assert/strict'
import { randomUUID } from 'node:crypto'
import { once } from 'node:events'
import { createServer } from 'node:http'
import test from 'node:test'
import { autenticarWorkerOperacional } from '../src/autenticacaoWorkerOperacional.js'

test('autenticacao operacional valida JWT e vinculo antes de entregar o cliente', async () => {
  const usuario = randomUUID()
  const encode = value => Buffer.from(JSON.stringify(value)).toString('base64url')
  const token = encode({ alg: 'HS256', typ: 'JWT' })+'.'+encode({
    sub: usuario, role: 'authenticated', exp: Math.floor(Date.now()/1000)+3600
  })+'.Zml4dHVyZQ'
  const renovado=token.slice(0,token.lastIndexOf('.')+1)+'cmVub3ZhZG8'
  const ambiente = {
    SUPABASE_PUBLISHABLE_KEY: 'sb_publishable_fixture',
    WORKER_AUTH_EMAIL: 'fixture@example.invalid',
    WORKER_AUTH_PASSWORD: randomUUID(),
    WORKER_OPERACIONAL_ID: randomUUID(),
    WORKER_BOT_ID: randomUUID(),
    WORKER_SESSAO_ID: randomUUID()
  }
  const chamadas = []
  let aceitar = true
  const server = createServer(async (req,res) => {
    const url = new URL(req.url,'http://localhost')
    const chunks = []
    for await (const chunk of req) chunks.push(chunk)
    chamadas.push({
      path: url.pathname,
      autorizado: req.headers.authorization === 'Bearer '+token,
      ...(req.headers.authorization === 'Bearer '+renovado && {renovado:true}),
      corpo: chunks.length ? JSON.parse(Buffer.concat(chunks)) : null
    })
    res.setHeader('content-type','application/json')
    if (url.pathname === '/auth/v1/token') {
      res.end(JSON.stringify({access_token:url.searchParams.get('grant_type')==='refresh_token'?renovado:token,refresh_token:'fixture',expires_in:3600,
        token_type:'bearer',user:{id:usuario}}))
    } else if (url.pathname === '/auth/v1/logout') {
      res.writeHead(204).end()
    } else {
      res.end(JSON.stringify(aceitar))
    }
  })
  server.listen(0,'127.0.0.1')
  await once(server,'listening')
  ambiente.SUPABASE_URL = 'http://127.0.0.1:'+server.address().port
  try {
    await assert.rejects(autenticarWorkerOperacional({...ambiente,SUPABASE_SECRET_KEY:'fixture'},
      'notificacao'),/Configuracao/)
    assert.equal(chamadas.length,0)
    const cliente = await autenticarWorkerOperacional(ambiente,'notificacao')
    try {
      assert.equal(chamadas[0].path,'/auth/v1/token')
      assert.deepEqual(chamadas[1],{
        path:'/rest/v1/rpc/verificar_worker_operacional',autorizado:true,
        corpo:{p_worker_id:ambiente.WORKER_OPERACIONAL_ID,p_bot_id:ambiente.WORKER_BOT_ID,
          p_sessao_id:ambiente.WORKER_SESSAO_ID,p_finalidade:'notificacao'}
      })
      const renovacao=await cliente.auth.refreshSession()
      assert.equal(renovacao.error,null)
      assert.equal(renovacao.data.user.id,usuario)
      await cliente.rpc('verificar_worker_operacional',chamadas[1].corpo)
      assert.equal(chamadas.at(-1).renovado,true)
      assert.deepEqual(chamadas.at(-1).corpo,chamadas[1].corpo)
    } finally {
      await cliente.auth.signOut({scope:'local'})
      await cliente.auth.stopAutoRefresh()
    }
    aceitar = false
    await assert.rejects(autenticarWorkerOperacional(ambiente,'notificacao'),/Autenticacao operacional recusada/)
    assert.equal(chamadas.at(-1).path,'/auth/v1/logout')
  } finally {
    server.closeAllConnections()
    await new Promise(resolve=>server.close(resolve))
  }
})
