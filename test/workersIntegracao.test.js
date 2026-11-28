import assert from 'node:assert/strict'
import { randomBytes, randomUUID } from 'node:crypto'
import { spawnSync } from 'node:child_process'
import { once } from 'node:events'
import test from 'node:test'
import { executarInclusaoIntegracao } from '../src/workerInclusaoGrupos.js'
import { criarCredenciaisTransporte, criarServidorWhatsAppSimulado } from '../src/transporteWhatsAppSimulado.js'

const ambiente = {
  SUPABASE_URL:'http://127.0.0.1:54321', INTEGRACAO_ORIGEM_AUTORIZADA:'http://127.0.0.1:54321',SUPABASE_PUBLISHABLE_KEY:'sb_publishable_local',
  INTEGRACAO_AUTH_EMAIL:'fixture@local.invalid',INTEGRACAO_AUTH_PASSWORD:'fixture',
  INTEGRACAO_CONFIRMADA:'SIM'
}

test('factory operacional bloqueia ferramentas auxiliares em ambiente de integração', () => {
  const modulo = new URL('../src/whatsapp.js',import.meta.url).href
  const resultado = spawnSync(process.execPath,['--input-type=module','-e',`
    import assert from 'node:assert/strict'
    import { createWhatsApp } from ${JSON.stringify(modulo)}
    assert.throws(() => createWhatsApp(), /Sessão WhatsApp real indisponível/)
  `],{ env:{ WORKER_GRUPOS_MODE:'INTEGRACAO' },encoding:'utf8',timeout:5000,windowsHide:true })
  assert.equal(resultado.status,0,resultado.stderr)
})

test('entrypoint interno recusa credencial privilegiada, sessão real e falha de Auth', async () => {
  const opcoes = { ambiente,execucaoId:randomUUID(),operacaoId:randomUUID(),
    transporte:{ porta:12345,token:randomBytes(32).toString('hex') } }
  const proibido = async () => assert.fail('Cliente carregado com configuração recusada.')
  await assert.rejects(executarInclusaoIntegracao({...opcoes,ambiente:{...ambiente,
    SUPABASE_SERVICE_ROLE_KEY:'fixture-privilegiada'}},proibido),/credencial privilegiada/)
  await assert.rejects(executarInclusaoIntegracao({...opcoes,ambiente:{...ambiente,
    WA_AUTH_DIR:'fixture-operacional'}},proibido),/WhatsApp operacional/)
  const carregar = async () => () => ({
    auth:{ signInWithPassword:async () => ({ error:true }),signOut:async () => {} },
    rpc:async () => assert.fail('RPC executada sem Auth.')
  })
  await assert.rejects(executarInclusaoIntegracao(opcoes,carregar),/recusada/)
})

test('entrypoint interno preserva a fase e proíbe fallback após falha de transporte ou prova incompatível', async t => {
  let instante=100
  const execucaoId=randomUUID()
  const titularId=randomUUID()
  const operacaoId=randomUUID()
  const token=randomBytes(32).toString('hex')
  const grupoJid=`mg-int-${randomUUID()}@g.us`
  const credenciais=criarCredenciaisTransporte({execucaoId,titularId,token,expiraEm:200,agora:()=>instante})
  let efeitos=0
  const servidor=criarServidorWhatsAppSimulado({ credenciais, autoridade:{
    consultar:()=>({id:grupoJid}), alterar:()=>{ efeitos++; return {eventoId:randomUUID()} },
    observar:()=>({ eventoId:randomUUID(),presenca:'presente',observacaoId:randomUUID() })
  } })
  servidor.listen(0,'127.0.0.1')
  await once(servidor,'listening')
  t.after(()=>{ servidor.closeAllConnections(); servidor.close() })
  const opcoes={ambiente,execucaoId,operacaoId,transporte:{porta:servidor.address().port,token}}
  const chamadas=[]
  const carregar = (autorizada = true, escopo = execucaoId) => async () => () => ({
    auth:{signInWithPassword:async()=>({data:{session:{},user:{id:titularId}}}),signOut:async()=>{}},
    async rpc(nome,p) {
      assert.ok(nome.endsWith('_integracao'), 'Fallback operacional proibido.')
      assert.equal(p.p_execucao_id,escopo)
      chamadas.push([nome,p.p_fase ?? p.p_status ?? null])
      if (nome==='verificar_execucao_integracao') return { data:autorizada }
      if (nome==='reivindicar_inclusao_integracao') return { data:[{
        operacao_id:operacaoId,lease_token:randomUUID(),grupo_jid:grupoJid,aluno_telefone:'+558191000012'
      }] }
      assert.ok(['transicionar_inclusao_integracao','finalizar_inclusao_integracao'].includes(nome))
      return { data:true }
    }
  })
  await assert.rejects(executarInclusaoIntegracao(opcoes,carregar(false)),/Execução indisponível/)
  assert.equal(chamadas.length,1)
  assert.equal((await executarInclusaoIntegracao(opcoes,carregar())).status,'indeterminada')
  assert.deepEqual(chamadas.at(-1),['finalizar_inclusao_integracao','indeterminada'])
  const outroEscopo = randomUUID()
  assert.equal((await executarInclusaoIntegracao({ ...opcoes,execucaoId:outroEscopo },
    carregar(true,outroEscopo))).status,'falha')
  instante=200
  assert.equal((await executarInclusaoIntegracao(opcoes,carregar())).status,'falha')
  instante=100
  credenciais.revogar()
  assert.equal((await executarInclusaoIntegracao(opcoes,carregar())).status,'falha')
  servidor.closeAllConnections()
  await new Promise(resolve => servidor.close(resolve))
  assert.equal((await executarInclusaoIntegracao(opcoes,carregar())).status,'falha')
  assert.equal(efeitos,1)
})
