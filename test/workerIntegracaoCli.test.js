import assert from 'node:assert/strict'
import { createHmac, randomBytes, randomUUID } from 'node:crypto'
import { createServer } from 'node:http'
import { spawn } from 'node:child_process'
import { once } from 'node:events'
import { tmpdir } from 'node:os'
import { fileURLToPath } from 'node:url'
import test from 'node:test'

const semWhatsAppReal='data:text/javascript,'+encodeURIComponent(`
 import { registerHooks } from 'node:module';
 registerHooks({resolve(id,ctx,next){
  if(id==='./whatsapp.js'||id==='@whiskeysockets/baileys')throw Error('Importação operacional indevida');
  return next(id,ctx);
 }});
`)

for (const [arquivo,modo,alvo,rpc] of [
 ['workerCriacaoGrupos.js','WORKER_CRIACAO_MODE','WORKER_CRIACAO_TURMA_ID','reservar_criacao_grupo_whatsapp_integracao'],
 ['workerInclusaoGrupos.js','WORKER_INCLUSAO_MODE','WORKER_INCLUSAO_OPERACAO_ID','reivindicar_inclusao_integracao'],
 ['workerGrupos.js','WORKER_GRUPOS_MODE','WORKER_GRUPOS_OPERACAO_ID','reivindicar_remocao_integracao'],
 ['worker.js','WORKER_MODE',null,'reivindicar_notificacoes_integracao']
]) {
 test(arquivo+' usa Auth e RPC restrita no modo INTEGRACAO',async()=>{
  const usuario=randomUUID(), execucao=randomUUID(), idAlvo=randomUUID()
  const codificar=obj=>Buffer.from(JSON.stringify(obj)).toString('base64url')
  const dados=codificar({alg:'HS256',typ:'JWT'})+'.'+codificar({sub:usuario,role:'magika_integracao',exp:Math.floor(Date.now()/1000)+3600})
  const token=dados+'.'+createHmac('sha256',randomBytes(32)).update(dados).digest('base64url')
  const password=randomBytes(16).toString('hex')
  const chamadas=[]
  let falha
  const servidor=createServer(async(req,res)=>{
   try {
    const blocos=[]
    for await(const bloco of req)blocos.push(bloco)
    const corpo=blocos.length?JSON.parse(Buffer.concat(blocos)):null
    const url=new URL(req.url,'http://127.0.0.1')
    chamadas.push(url.pathname)
    res.setHeader('content-type','application/json')
    if(url.pathname==='/auth/v1/token'){
     assert.equal(url.searchParams.get('grant_type'),'password')
     assert.ok(corpo.password===password,'Credencial sintética divergente')
     res.end(JSON.stringify({user:{id:usuario},access_token:token,refresh_token:'fixture-local',expires_in:3600,token_type:'bearer'}))
    } else if(url.pathname==='/auth/v1/logout'){
     res.writeHead(204).end()
    } else {
     assert.ok(req.headers.authorization==='Bearer '+token,'RPC sem sessão sintética')
     assert.equal(corpo.p_execucao_id,execucao)
     if(url.pathname==='/rest/v1/rpc/verificar_execucao_integracao')res.end('true')
     else {
      assert.equal(url.pathname,'/rest/v1/rpc/'+rpc)
      if(alvo)assert.equal(corpo.p_operacao_id??corpo.p_turma_id,idAlvo)
      res.end(JSON.stringify(alvo==='WORKER_CRIACAO_TURMA_ID'?[{status:'aguardando_aluno'}]:[]))
     }
    }
   } catch(erro){
    falha=erro
    res.writeHead(500).end('{}')
   }
  })
  servidor.listen(0,'127.0.0.1')
  await once(servidor,'listening')
  const origem='http://127.0.0.1:'+servidor.address().port
  const env={SystemRoot:process.env.SystemRoot,[modo]:'INTEGRACAO',
   ...(alvo&&{[alvo]:idAlvo}), SUPABASE_URL:origem, SUPABASE_PUBLISHABLE_KEY:'sb_publishable_fixture_local',
   INTEGRACAO_ORIGEM_AUTORIZADA:origem, INTEGRACAO_CONFIRMADA:'SIM', INTEGRACAO_EXECUCAO_ID:execucao,
   INTEGRACAO_AUTH_EMAIL:'executor@example.com', INTEGRACAO_AUTH_PASSWORD:password,
   INTEGRACAO_TRANSPORTE_PORTA:'1', INTEGRACAO_TRANSPORTE_TOKEN:randomBytes(32).toString('hex'),
   INTEGRACAO_JOURNAL_DIR:tmpdir(), INTEGRACAO_NAMESPACE_ID:randomUUID(),
   INTEGRACAO_JOURNAL_KEY:randomBytes(32).toString('hex'), INTEGRACAO_CONTA_SIMULADA:'491760000000@s.whatsapp.net'}
  const filho=spawn(process.execPath,['--import',semWhatsAppReal,fileURLToPath(new URL('../src/'+arquivo,import.meta.url))],{env})
  let log=''
  for(const canal of [filho.stdout,filho.stderr])canal.on('data',p=>log+=p)
  const timer=setTimeout(()=>filho.kill(),10000)
  try {
   const [codigo]=await once(filho,'close')
   if(falha)throw falha
   assert.equal(codigo,0,'Ciclo sintético não terminou com sucesso')
   assert.deepEqual(chamadas,['/auth/v1/token','/rest/v1/rpc/verificar_execucao_integracao','/rest/v1/rpc/'+rpc,'/auth/v1/logout'])
   assert.ok(!log.includes(token)&&!log.includes(password)&&!log.includes(env.INTEGRACAO_TRANSPORTE_TOKEN),'Registro revelou credencial sintética')
  } finally {
   clearTimeout(timer)
   servidor.closeAllConnections()
   await new Promise(resolve=>servidor.close(resolve))
  }
 })
}
