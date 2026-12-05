import assert from 'node:assert/strict'
import { spawnSync } from 'node:child_process'
import { createHmac, randomBytes, randomUUID } from 'node:crypto'
import { setTimeout as esperar } from 'node:timers/promises'

const imagem='postgrest/postgrest:v14.18@sha256:c7cd7e265a85b05248abf53f4473fcec7e327c282d0bd0cf60f1551996d09fcf'

async function comRestCatalogo({container,banco,sql},verificar) {
 assert.match(container,/^magika-catalogo-[a-f0-9]{10}$/)
 assert.match(banco,/^magika_(?:adaptador_[a-f0-9]{8}|concorrencia_[a-f0-9]{10})$/)
 const sufixo=randomBytes(6).toString('hex')
 const rede='magika-rest-h1-'+sufixo, api=rede+'-api', login='magika_rest_h1_'+sufixo
 const senha=randomBytes(24).toString('hex'), chave=randomBytes(32).toString('hex')
 const [admin,operador,desconhecido]=Array.from({length:3},()=>randomUUID())
 const docker=(args,env)=>{
  const r=spawnSync('docker',args,{encoding:'utf8',timeout:90000,env})
  assert.equal(r.status,0,'Docker REST H1 falhou em '+args[0])
  return r.stdout.trim()
 }
 const jwt=(sub,exp,segredo=chave)=>{
  const codificar=payload=>Buffer.from(JSON.stringify(payload)).toString('base64url')
  const dados=codificar({alg:'HS256',typ:'JWT'})+'.'+codificar({role:'authenticated',sub,exp})
  return dados+'.'+createHmac('sha256',segredo).update(dados).digest('base64url')
 }
 let criada=false, conectada=false, loginCriado=false, apiIniciada=false
 try {
  sql(banco,`BEGIN;
    CREATE ROLE ${login} LOGIN NOINHERIT PASSWORD '${senha}';
    GRANT anon,authenticated TO ${login} WITH SET TRUE, INHERIT FALSE, ADMIN FALSE;
    INSERT INTO auth.users(id) VALUES('${admin}'),('${operador}'),('${desconhecido}');
    INSERT INTO magika_private.usuarios_perfis(usuario_id,perfil,ativo)
      VALUES('${admin}','administrador',true),('${operador}','operador',true);
    COMMIT;`)
  loginCriado=true
  docker(['network','create',rede]);criada=true
  docker(['network','connect',rede,container]);conectada=true
  const env={...process.env,PGRST_DB_URI:`postgres://${login}:${senha}@${container}:5432/${banco}`,
   PGRST_DB_SCHEMAS:'public',PGRST_DB_ANON_ROLE:'anon',PGRST_JWT_SECRET:chave}
  docker(['run','--detach','--name',api,'--network',rede,'--publish','127.0.0.1::3000',
   '--env','PGRST_DB_URI','--env','PGRST_DB_SCHEMAS','--env','PGRST_DB_ANON_ROLE','--env','PGRST_JWT_SECRET',imagem],env)
  apiIniciada=true
  const m=/^127\.0\.0\.1:(\d+)$/.exec(docker(['port',api,'3000/tcp']))
  assert.ok(m,'PostgREST sem porta loopback')
  const rpc=async (nome,token,body={})=>{
   const headers={'Content-Type':'application/json'}
   if(token)headers.Authorization='Bearer '+token
   const r=await fetch('http://127.0.0.1:'+m[1]+'/rpc/'+nome,{method:'POST',headers,body:JSON.stringify(body),signal:AbortSignal.timeout(3000)})
   return {status:r.status,dados:await r.json()}
  }
  const esperarRpc=async (nome,token,params={})=>{
   let pronta=false
   for(let i=0;i<35&&!pronta;i++) {
    try {pronta=(await rpc(nome,token,params)).status===200} catch {}
    if(!pronta)await esperar(200)
   }
   assert.ok(pronta,'PostgREST não disponibilizou a consulta autenticada')
  }
  await verificar({rpc,jwt,admin,operador,desconhecido,esperarRpc})
 } finally {
  try {if(apiIniciada)docker(['rm','-f',api])} finally {
   try {if(conectada)docker(['network','disconnect',rede,container])} finally {
    try {if(criada)docker(['network','rm',rede])} finally {if(loginCriado)sql('postgres','DROP ROLE '+login)}
   }
  }
 }
}

export function verificarRestCentral(contexto) {
 return comRestCatalogo(contexto,async ({rpc,jwt,admin,operador,desconhecido,esperarRpc})=>{
  const nome='crm_listar_tentativas_esgotadas', exp=Math.floor(Date.now()/1000)+180
  await esperarRpc(nome,jwt(admin,exp))
  for(const [id,perfil] of [[admin,'administrador'],[operador,'operador']]) {
   const token=jwt(id,exp)
   const consulta=await rpc(nome,token,{p_limite:100})
   assert.equal(consulta.status,200)
   assert.equal(consulta.dados.limite_tentativas,3)
   assert.ok(['operacoes','indeterminadas','falhas_definitivas'].every(k=>Array.isArray(consulta.dados[k])))
   const snapshot=await rpc('crm_dashboard_snapshot',token)
   assert.equal(snapshot.status,200)
   assert.equal(snapshot.dados.perfil,perfil)
   assert.deepEqual(snapshot.dados.central_operacoes,consulta.dados)
  }
  assert.equal((await rpc(nome)).status,401)
  assert.equal((await rpc(nome,jwt(admin,exp,randomBytes(32)))).status,401)
  assert.equal((await rpc(nome,jwt(admin,exp-600))).status,401)
  assert.equal((await rpc(nome,jwt(desconhecido,exp))).status,403)
  assert.equal((await rpc(nome,jwt(admin,exp),{p_limite:101})).status,400)
  console.log('OK REST Central de Operacoes: administrador e operador, snapshot e cinco negativas')
 })
}

export function verificarRestMarcos(contexto) {
 return comRestCatalogo(contexto,async ({rpc,jwt,admin,operador,desconhecido,esperarRpc})=>{
  const nome='crm_marcos_notificacao_operacao', exp=Math.floor(Date.now()/1000)+180
  const hoje=new Intl.DateTimeFormat('sv-SE',{timeZone:'America/Sao_Paulo'}).format(new Date())
  const params={p_dia:hoje}
  await esperarRpc(nome,jwt(admin,exp),params)
  for(const id of [admin,operador]) {
   const resposta=await rpc(nome,jwt(id,exp),params)
   assert.equal(resposta.status,200)
   assert.equal(resposta.dados.modo,'pausado')
   assert.equal(resposta.dados.oportunidades.length,1)
   const [oportunidade]=resposta.dados.oportunidades
   assert.equal(oportunidade.estado,'encerrada')
   assert.equal(oportunidade.motivo,'janela_encerrada')
   assert.equal(oportunidade.decisao.considerados.length,1)
   assert.ok(!('aluno_id' in oportunidade)&&!('notificacao_id' in oportunidade)&&!('mensagem' in oportunidade))
  }
  assert.equal((await rpc(nome,null,params)).status,401)
  assert.equal((await rpc(nome,jwt(admin,exp-600),params)).status,401)
  assert.equal((await rpc(nome,jwt(desconhecido,exp),params)).status,403)
  assert.equal((await rpc(nome,jwt(admin,exp),{p_dia:'2000-01-01'})).status,400)
  contexto.sql(contexto.banco,"UPDATE magika_private.usuarios_perfis SET ativo=false WHERE usuario_id='"+operador+"'")
  assert.equal((await rpc(nome,jwt(operador,exp),params)).status,403)
  console.log('OK PostgREST M08: dois perfis, oportunidade registrada e cinco negativas')
 })
}
