import assert from 'node:assert/strict'
import { spawnSync } from 'node:child_process'
import { randomBytes } from 'node:crypto'
import { mkdtemp, readFile, rm, rmdir, writeFile } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { setTimeout as esperar } from 'node:timers/promises'

const appsmith='magika-appsmith-h1-runtime'

export async function prepararBackendAppsmithH1({container,database,psql}) {
 assert.match(container,/^magika-catalogo-[a-f0-9]{10}$/)
 assert.match(database,/^magika_concorrencia_[a-f0-9]{10}$/)
 const sufixo=randomBytes(5).toString('hex')
 const base='magika-app-h1-'+sufixo
 const rede=base+'-rede', auth=base+'-auth', rest=base+'-rest', api=base+'-api'
 const bancoAuth='magika_auth_app_'+sufixo, loginRest='magika_app_rest_'+sufixo
 const segredo=randomBytes(32).toString('hex')
 const senhaRest=randomBytes(24).toString('hex')
 const pasta=await mkdtemp(join(tmpdir(),'magika-appsmith-backend-h1-'))
 const config=join(pasta,'default.conf')
 const arquivo=join(pasta,'contas-sinteticas.json')
 const recursos=[]
 const docker=(args,env={})=>{
  const r=spawnSync('docker',args,{env:{...process.env,...env},encoding:'utf8',timeout:90000})
  assert.equal(r.status,0,'Docker de Appsmith falhou em '+args[0])
  return r.stdout.trim()
 }
 const porta=(nome,interna)=>{
  const m=/^127\.0\.0\.1:(\d+)$/.exec(docker(['port',nome,interna+'/tcp']))
  assert.ok(m,'Serviço sem porta de loopback')
  return 'http://127.0.0.1:'+m[1]
 }
 const subir=(nome,imagem,port,env={},args=[])=>{
  docker(['run','--detach','--name',nome,'--network',rede,'--publish','127.0.0.1::'+port,
   ...Object.keys(env).flatMap(k=>['--env',k]),...args,imagem],env)
  recursos.push(['rm','-f',nome])
 }
 const aguardarHttp=async (url,servico)=>{
  for(let i=0;i<50;i++){
   try {if((await fetch(url,{signal:AbortSignal.timeout(1000)})).ok)return} catch {}
   await esperar(250)
  }
  const estado=docker(['inspect','--format','{{.State.Status}}/{{.State.ExitCode}}',servico])
  throw Error('Serviço sintético indisponível ('+estado+')')
 }
 const post=async(url,body,token)=>{
  const headers={'Content-Type':'application/json'}
  if(token)headers.Authorization='Bearer '+token
  const r=await fetch(url,{method:'POST',headers,body:JSON.stringify(body),signal:AbortSignal.timeout(5000)})
  return {status:r.status,dados:await r.json()}
 }
 try {
  docker(['network','create',rede]);recursos.push(['network','rm',rede])
  for(const nome of [container,appsmith]){
   docker(['network','connect',rede,nome]);recursos.push(['network','disconnect',rede,nome])
  }
  docker(['exec',container,'createdb','-U','postgres',bancoAuth])
  docker(['exec',container,'psql','-U','postgres','-d',bancoAuth,'-v','ON_ERROR_STOP=1','-c','CREATE SCHEMA auth; CREATE EXTENSION pgcrypto;'])
  psql(`CREATE ROLE ${loginRest} LOGIN NOINHERIT PASSWORD '${senhaRest}';
    GRANT anon,authenticated TO ${loginRest} WITH SET TRUE, INHERIT FALSE, ADMIN FALSE;`)
  psql(await readFile(new URL('./fixtures_appsmith_runtime_etapa15.sql',import.meta.url),'utf8'))
  subir(auth,'public.ecr.aws/supabase/gotrue:v2.198.0',9999,{
   GOTRUE_DB_DRIVER:'postgres',GOTRUE_DB_NAMESPACE:'auth',GOTRUE_DB_DATABASE_URL:`postgres://postgres@${container}:5432/${bancoAuth}?sslmode=disable&search_path=auth%2Cpublic`,
   GOTRUE_API_HOST:'0.0.0.0',GOTRUE_API_PORT:'9999',API_EXTERNAL_URL:`http://${auth}:9999`,
   GOTRUE_SITE_URL:'http://127.0.0.1',GOTRUE_JWT_SECRET:segredo,GOTRUE_JWT_EXP:'3600',
   GOTRUE_JWT_ADMIN_ROLES:'service_role',GOTRUE_JWT_DEFAULT_GROUP_NAME:'authenticated',GOTRUE_JWT_AUD:'authenticated',
   GOTRUE_EXTERNAL_EMAIL_ENABLED:'true',GOTRUE_MAILER_AUTOCONFIRM:'true',GOTRUE_DISABLE_SIGNUP:'false'
  })
  await aguardarHttp(porta(auth,9999)+'/health',auth)
  subir(rest,'postgrest/postgrest:v14.18@sha256:c7cd7e265a85b05248abf53f4473fcec7e327c282d0bd0cf60f1551996d09fcf',3000,{
   PGRST_DB_URI:`postgres://${loginRest}:${senhaRest}@${container}:5432/${database}`,
   PGRST_DB_SCHEMAS:'public',PGRST_DB_ANON_ROLE:'anon',PGRST_JWT_SECRET:segredo
  })
  await writeFile(config,`server { listen 80;
   location /auth/v1/ { proxy_pass http://${auth}:9999/; }
   location /rest/v1/ { proxy_pass http://${rest}:3000/; }
  }`)
  subir(api,'nginx:1.28-alpine',80,{},['--mount',`type=bind,source=${config},target=/etc/nginx/conf.d/default.conf,readonly`])
  const gateway=porta(api,80)
  await aguardarHttp(gateway+'/auth/v1/health',api)
  const contas={}
  for(const perfil of ['administrador','operador']){
   const conta={email:`${perfil}-${sufixo}@example.com`,password:randomBytes(18).toString('hex')}
   const signup=await post(gateway+'/auth/v1/signup',conta)
   if(signup.status!==200){
    const logs=spawnSync('docker',['logs','--tail','15',auth],{encoding:'utf8',timeout:5000})
    const causas=(logs.stdout+'\n'+logs.stderr).split(/\r?\n/).flatMap(linha=>{
     try {
      const item=JSON.parse(linha)
      return [item.error,item.msg].filter(t=>typeof t==='string'&&/error|unable|failed/i.test(t))
     } catch {return []}
    }).map(t=>t.replace(/postgres(?:ql)?:\/\/\S+/gi,'[uri]').replace(/\S+@\S+/g,'[email]').replace(/[0-9a-f]{32,}/gi,'[id]'))
    throw Error('GoTrue recusou conta sintética: '+signup.status+' '+causas.join(' | ').slice(0,450))
   }
   const sessao=await post(gateway+'/auth/v1/token?grant_type=password',conta)
   assert.equal(sessao.status,200,'GoTrue não autenticou conta sintética')
   const id=sessao.dados.user.id
   assert.match(id,/^[0-9a-f-]{36}$/)
   psql(`INSERT INTO auth.users(id,email) VALUES('${id}','${conta.email}');
     INSERT INTO magika_private.usuarios_perfis(usuario_id,perfil,ativo) VALUES('${id}','${perfil}',true);`)
   const snapshot=await post(gateway+'/rest/v1/rpc/crm_dashboard_snapshot',{},sessao.dados.access_token)
   assert.equal(snapshot.status,200,'Snapshot recusou a sessão GoTrue')
   assert.equal(snapshot.dados.perfil,perfil)
   assert.ok(Array.isArray(snapshot.dados.central_operacoes.operacoes))
   contas[perfil]=conta
  }
  await writeFile(arquivo,JSON.stringify({url:`http://${api}`,host:gateway,contas}),{mode:0o600})
  console.log('OK GoTrue e PostgREST reais: administrador e operador autenticados no backend descartável')
  console.log('APP_H1_DATASOURCE '+`http://${api}`)
  console.log('APP_H1_FIXTURES '+arquivo)
  const duracao=Number(process.env.MAGIKA_APPSMITH_H1_SEGUNDOS||900)
  assert.ok(Number.isInteger(duracao)&&duracao>=1&&duracao<=3600)
  await new Promise(resolve=>{
   const terminar=()=>{clearTimeout(timer);process.off('SIGINT',terminar);process.off('SIGTERM',terminar);resolve()}
   const timer=setTimeout(terminar,duracao*1000)
   process.once('SIGINT',terminar)
   process.once('SIGTERM',terminar)
  })
 } finally {
  for(const recurso of recursos.reverse()){
   try {docker(recurso)} catch {console.error('Falha ao remover recurso descartável '+recurso[0])}
  }
  await Promise.all([rm(arquivo,{force:true}),rm(config,{force:true})])
  await rmdir(pasta)
 }
}
