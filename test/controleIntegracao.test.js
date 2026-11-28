
import assert from 'node:assert/strict'
import { test } from 'node:test'
import { executarControleIntegracao } from '../src/controleIntegracao.js'

const id='a1400000-0000-4000-8000-000000000011'
const config={
  INTEGRACAO_CONFIRMADA:'SIM',SUPABASE_URL:'http://127.0.0.1:54321', INTEGRACAO_ORIGEM_AUTORIZADA:'http://127.0.0.1:54321',
  SUPABASE_PUBLISHABLE_KEY:'sb_publishable_fixture',INTEGRACAO_AUTH_EMAIL:'fixture@example.invalid',
  INTEGRACAO_AUTH_PASSWORD:'senha-ficticia'
}
const args=['verificar',id]

test('controle autentica identidade dedicada e chama RPC restrita',async()=>{
  const chamadas=[]
  const carregar=async()=> (url,chave,opcoes)=>{
    assert.equal(url,config.SUPABASE_URL)
    assert.equal(chave,config.SUPABASE_PUBLISHABLE_KEY)
    assert.equal(opcoes.auth.persistSession,false)
    return {
      auth:{
        async signInWithPassword(){chamadas.push('login');return {data:{session:{},user:{id}}}},
        async signOut({scope}){assert.equal(scope,'local');chamadas.push('logout')}
      },
      async rpc(nome,parametros){
        assert.equal(nome,'verificar_execucao_integracao')
        assert.deepEqual(parametros,{p_execucao_id:id})
        chamadas.push('rpc')
        return {data:true}
      }
    }
  }
  assert.equal(await executarControleIntegracao(args,config,carregar),true)
  assert.deepEqual(chamadas,['login','rpc','logout'])
})

test('controle bloqueia credencial privilegiada e URL alheia antes do SDK',async()=>{
  const bloquear=async()=>assert.fail('SDK carregado indevidamente')
  await assert.rejects(executarControleIntegracao(args,{...config,SUPABASE_SECRET_KEY:'fixture'},bloquear),/privilegiada/)
  await assert.rejects(executarControleIntegracao(args,{...config,SUPABASE_PUBLISHABLE_KEY:'sb_secret_fixture'},bloquear),/chave publica/)
  await assert.rejects(executarControleIntegracao(args,{...config,SUPABASE_URL:'https://fixture.invalid'},bloquear),/fora do escopo/)
  await assert.rejects(executarControleIntegracao(['rpc_legada',id],config,bloquear),/invalidos/)
})

test('falha de login nao chama RPC nem retorna detalhes do provedor',async()=>{
  const carregar=async()=>()=>({
    auth:{async signInWithPassword(){return {error:{message:'detalhes-do-provedor'}}},async signOut(){}},
    rpc(){assert.fail('RPC executada sem sessao')}
  })
  await assert.rejects(executarControleIntegracao(args,config,carregar),
    erro=>erro.message==='Autenticacao de integracao recusada.')
})

const sdkBloqueado = async () => assert.fail('SDK carregado indevidamente')

test('controle exige origem autorizada configurada separadamente', async () => {
  for (const origem of [undefined, '']) {
    await assert.rejects(executarControleIntegracao(args, {
      ...config, INTEGRACAO_ORIGEM_AUTORIZADA: origem
    }, sdkBloqueado), /origem autorizada/i)
  }
})

test('controle rejeita origens invalidas e curingas', async () => {
  for (const origem of ['*', 'http://*.localhost', 'http://localhost:65536', 'http://localhost/', 'http://localhost:80']) {
    await assert.rejects(executarControleIntegracao(args, {
      ...config, INTEGRACAO_ORIGEM_AUTORIZADA: origem
    }, sdkBloqueado), /origem autorizada|fora do escopo/i)
  }
})

test('controle exige URL de conexao na origem exata autorizada', async () => {
  for (const url of [undefined, 'http://127.0.0.1:54322', 'http://localhost:54321']) {
    await assert.rejects(executarControleIntegracao(args, {
      ...config, SUPABASE_URL: url
    }, sdkBloqueado), /fora do escopo/)
  }
})

test('controle recusa URL remota mesmo quando as duas configuracoes coincidem', async () => {
  const url = 'https://fixture.example.invalid'
  await assert.rejects(executarControleIntegracao(args, {
    ...config, INTEGRACAO_ORIGEM_AUTORIZADA: url, SUPABASE_URL: url
  }, sdkBloqueado), /origem autorizada/i)
})

test('controle rejeita aliases, credenciais, caminhos, fragmentos e consultas', async () => {
  for (const url of [
    'http://127.1:54321', 'http://2130706433:54321',
    'http://127.0.0.1:54321@fixture.example.invalid',
    'http://fixture@127.0.0.1:54321',
    'http://127.0.0.1:54321/path', 'http://127.0.0.1:54321/#', 'http://127.0.0.1:54321/?'
  ]) {
    await assert.rejects(executarControleIntegracao(args, {
      ...config, SUPABASE_URL: url
    }, sdkBloqueado), /fora do escopo/)
  }
})

test('controle aceita a origem loopback explicitamente autorizada com barra na conexao', async () => {
  const origem = 'http://localhost:54321'
  const carregar = async () => url => {
    assert.equal(url, origem)
    return {
      auth: {
        async signInWithPassword() { return { data: { session: {}, user: { id } } } },
        async signOut() {}
      },
      async rpc() { return { data: true } }
    }
  }
  assert.equal(await executarControleIntegracao(args, {
    ...config, SUPABASE_URL: origem + '/', INTEGRACAO_ORIGEM_AUTORIZADA: origem
  }, carregar), true)
})
