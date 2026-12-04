import { homologarParticipacaoOperacional, homologarReinicioCriacao } from './reinicio_worker_criacao_etapa15.mjs'
import { homologarReinicioNotificacao } from './reinicio_worker_notificacao_etapa15.mjs'
import { autenticarWorkerOperacional, clienteRpcWorkerOperacional, encerrarClienteWorkerOperacional } from '../../src/autenticacaoWorkerOperacional.js'
import assert from 'node:assert/strict'
import { spawnSync } from 'node:child_process'
import { randomBytes,randomUUID } from 'node:crypto'
import { mkdtemp, readFile, rename, rm, rmdir, writeFile } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { setTimeout as esperar } from 'node:timers/promises'
import { verificarExpiracaoAuth } from './expiracao_auth_appsmith_etapa15.mjs'

export async function prepararBackendAppsmithH1({container,database,psql,client,connectionString,administrativo=false,whatsappLab=false}) {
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
 const controle=whatsappLab ? process.env.MAGIKA_WHATSAPP_LAB_CONTROLE : undefined
 const recursos=[]
 const etiqueta='org.magika.lab.execucao='+sufixo
 const existe=(tipo,nome)=>docker(tipo==='container'?['ps','-a','--filter','name=^/'+nome+'$','--format','{{.Names}}']:['network','ls','--format','{{.Name}}']).split(/\r?\n/).includes(nome)
 const dono=(tipo,nome)=>docker(tipo==='container'?['inspect','--format','{{index .Config.Labels "org.magika.lab.execucao"}}',nome]:['network','inspect','--format','{{index .Labels "org.magika.lab.execucao"}}',nome])===sufixo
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
  assert.ok(!existe('container',nome),'Identidade de servico ja existe')
  recursos.push(()=>{
   if(existe('container',nome)){
    assert.ok(dono('container',nome),'Recusa de remover servico de terceiros')
    const mounts=JSON.parse(docker(['inspect','--format','{{json .Mounts}}',nome]))
    const volumes=mounts.filter(m=>m.Type==='volume').map(m=>m.Name)
    // Nenhum volume nomeado ou preexistente e fornecido a estes servicos.
    docker(['rm','-f','-v',nome])
    assert.ok(!existe('container',nome),'Servico residual')
    const restantes=docker(['volume','ls','--format','{{.Name}}']).split(/\r?\n/)
    assert.ok(volumes.every(v=>!restantes.includes(v)),'Volume de servico residual; preservar para revisao')
   }
   console.log('OK limpeza LAB servico='+nome)
  })
  docker(['run','--detach','--name',nome,'--label',etiqueta,'--network',rede,'--publish','127.0.0.1::'+port,
   ...Object.keys(env).flatMap(k=>['--env',k]),...args,imagem],env)
  assert.ok(dono('container',nome),'Servico sem propriedade comprovada')
  console.log('LAB recurso servico='+nome+' execucao='+sufixo)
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
  assert.ok(!existe('network',rede),'Identidade de rede ja existe')
  recursos.push(()=>{
   if(existe('network',rede)){
    assert.ok(dono('network',rede),'Recusa de remover rede de terceiros')
    docker(['network','rm',rede])
   }
   assert.ok(!existe('network',rede),'Rede descartavel residual')
   console.log('OK limpeza LAB rede='+rede)
  })
  docker(['network','create','--label',etiqueta,rede])
  assert.ok(dono('network',rede),'Rede sem propriedade comprovada')
  console.log('LAB recurso rede='+rede+' execucao='+sufixo)
  // CI usa somente backend descartavel; o Appsmith local continua opcional nesse ensaio.
  const somenteBackend=whatsappLab||process.env.MAGIKA_H1_SOMENTE_BACKEND==='SIM'
  const appsmith=process.env.MAGIKA_H1_APPSMITH_CONTAINER??'magika-appsmith-h1-runtime'
  assert.match(appsmith,/^magika-appsmith-h1-(runtime|[a-f0-9]{10})$/)
  for(const nome of somenteBackend?[container]:[container,appsmith]){
   docker(['network','connect',rede,nome]);recursos.push(()=>docker(['network','disconnect',rede,nome]))
  }
  docker(['exec',container,'createdb','-U','postgres',bancoAuth])
  docker(['exec',container,'psql','-U','postgres','-d',bancoAuth,'-v','ON_ERROR_STOP=1','-c','CREATE SCHEMA auth; CREATE EXTENSION pgcrypto;'])
  psql(`CREATE ROLE ${loginRest} LOGIN NOINHERIT PASSWORD '${senhaRest}';
    GRANT anon,authenticated TO ${loginRest} WITH SET TRUE, INHERIT FALSE, ADMIN FALSE;`)
  psql(await readFile(new URL('./fixtures_appsmith_runtime_etapa15.sql',import.meta.url),'utf8'))
  const imagemAuth='public.ecr.aws/supabase/gotrue:v2.198.0'
  const envAuth={
   GOTRUE_DB_DRIVER:'postgres',GOTRUE_DB_NAMESPACE:'auth',GOTRUE_DB_DATABASE_URL:`postgres://postgres@${container}:5432/${bancoAuth}?sslmode=disable&search_path=auth%2Cpublic`,
   GOTRUE_API_HOST:'0.0.0.0',GOTRUE_API_PORT:'9999',API_EXTERNAL_URL:`http://${auth}:9999`,
   GOTRUE_SITE_URL:'http://127.0.0.1',GOTRUE_JWT_SECRET:segredo,GOTRUE_JWT_EXP:'3600',
   GOTRUE_JWT_ADMIN_ROLES:'service_role',GOTRUE_JWT_DEFAULT_GROUP_NAME:'authenticated',GOTRUE_JWT_AUD:'authenticated',
   GOTRUE_EXTERNAL_EMAIL_ENABLED:'true',GOTRUE_MAILER_AUTOCONFIRM:'true',GOTRUE_DISABLE_SIGNUP:'false'
  }
  subir(auth,imagemAuth,9999,envAuth)
  await aguardarHttp(porta(auth,9999)+'/health',auth)
  if(administrativo){
   // O GoTrue do laboratório usa outro banco no mesmo cluster. As RPCs leem e
   // travam a linha real de sessão por FDW, inclusive após revogação pelo GoTrue.
   psql(`CREATE EXTENSION postgres_fdw;
    ALTER TABLE auth.sessions RENAME TO sessions_catalogo;
    CREATE SERVER magika_auth_lab FOREIGN DATA WRAPPER postgres_fdw
     OPTIONS (host '127.0.0.1',port '5432',dbname '${bancoAuth}');
    CREATE USER MAPPING FOR postgres SERVER magika_auth_lab OPTIONS (user 'postgres');
    CREATE FOREIGN TABLE auth.sessions (
     id uuid,user_id uuid,created_at timestamptz,updated_at timestamptz,not_after timestamptz,aal text
    ) SERVER magika_auth_lab OPTIONS (schema_name 'auth',table_name 'sessions');`)
  }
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
  const contas={}, cenariosAuth=[]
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
   const rpcCursos=gateway+'/rest/v1/rpc/'
   const nomeCurso=`Curso sintético ${perfil} ${sufixo}`
   const salvarCurso=(dados,token)=>post(rpcCursos+'crm_curso_salvar_form_mvp',
    {p_payload:JSON.stringify(dados)},token)
   const curso={nome:nomeCurso,formato:'turma'}
   const criado=await salvarCurso(curso,sessao.dados.access_token)
   assert.equal(criado.status,200,'Cadastro de curso via REST recusado para '+perfil)
   assert.match(criado.dados,/^[0-9a-f-]{36}$/)
   const edicao={...curso,id:criado.dados,nome:nomeCurso+' editado'}
   const atualizado=await salvarCurso(edicao,sessao.dados.access_token)
   assert.equal(atualizado.status,200,'Edição de curso via REST recusada para '+perfil)
   assert.equal(atualizado.dados,criado.dados)
   const lista=await post(rpcCursos+'crm_cursos_listar_mvp',{},sessao.dados.access_token)
   assert.equal(lista.status,200)
   assert.deepEqual(lista.dados.filter(item=>item.id===criado.dados).map(item=>item.nome),[edicao.nome])
   const semSessao=await salvarCurso({...edicao,nome:nomeCurso+' indevido'})
   assert.equal(semSessao.status,401)
   console.log('OK REST cursos '+perfil+': cadastro, edicao, releitura e recusa sem sessao')
   for(const tabela of ['alunos','turmas','matriculas','pagamentos']){
    const direto=await post(gateway+'/rest/v1/'+tabela,{},sessao.dados.access_token)
    assert.equal(direto.status,403,'Gravacao direta exposta para '+perfil+': '+tabela)
    assert.equal(direto.dados.code,'42501')
   }
   console.log('OK REST '+perfil+': gravacao direta recusada para alunos, turmas, matriculas e pagamentos')
   // Renovacao e revogacao reais no GoTrue descartavel. A revogacao do refresh
   // nao implica invalidacao imediata do access token anteriormente emitido.
   if(somenteBackend&&!whatsappLab){
    cenariosAuth.push({perfil,conta,id,rpc:'crm_dashboard_snapshot',args:{},
     validar:dados=>assert.equal(dados.perfil,perfil)})
    const renovar=refresh_token=>post(gateway+'/auth/v1/token?grant_type=refresh_token',{refresh_token})
    const renovada=await renovar(sessao.dados.refresh_token)
    assert.equal(renovada.status,200,'Refresh valido recusado')
    assert.equal(renovada.dados.user.id,id)
    assert.notEqual(renovada.dados.refresh_token,sessao.dados.refresh_token)
    const recuperada=await post(gateway+'/rest/v1/rpc/crm_dashboard_snapshot',{},renovada.dados.access_token)
    assert.equal(recuperada.status,200)
    assert.equal(recuperada.dados.perfil,perfil)
    const logout=await fetch(gateway+'/auth/v1/logout?scope=global',{method:'POST',
     headers:{Authorization:'Bearer '+renovada.dados.access_token},signal:AbortSignal.timeout(5000)})
    assert.ok(logout.ok,'Logout GoTrue recusado')
    assert.ok((await renovar(renovada.dados.refresh_token)).status>=400,'Refresh revogado aceito')
    const residual=await post(gateway+'/rest/v1/rpc/crm_dashboard_snapshot',{},renovada.dados.access_token)
    assert.ok([200,401,403].includes(residual.status))
    if(residual.status===200)assert.equal(residual.dados.perfil,perfil)
    console.log('OK GoTrue '+perfil+': refresh rotacionado, logout e rejeicao do refresh revogado; access residual '+residual.status)
   }
   contas[perfil]=conta
  }
  let operacoesAdministrativas
  if(administrativo&&!whatsappLab){
   const {ensaiarOperacoesAdministrativas}=await import('./operacoes_administrativas_m08.mjs')
   operacoesAdministrativas=await ensaiarOperacoesAdministrativas({gateway,contas,post,client,segredoSintetico:segredo})
  }
  const workersLab={}
  const botOperacional='cc010000-0000-4000-8000-000000000001'
  const sessaoOperacional=randomUUID()
  psql(`INSERT INTO public.sessoes_bot(id,bot_id,estado,conectado_em)
    VALUES('${sessaoOperacional}','${botOperacional}','conectado',now());`)
  const finalidades=administrativo?['criacao','inclusao','remocao','notificacao']:['notificacao','inclusao','remocao','criacao']
  for(const finalidade of finalidades){
   const conta={email:`worker-${finalidade}-${sufixo}@example.com`,password:randomBytes(18).toString('hex')}
   const signup=await post(gateway+'/auth/v1/signup',conta)
   assert.equal(signup.status,200,'GoTrue recusou conta operacional sintetica')
   const usuario=signup.dados.user.id
   assert.match(usuario,/^[0-9a-f-]{36}$/)
   const worker=randomUUID()
   psql(`INSERT INTO auth.users(id,email) VALUES('${usuario}','${conta.email}');
     INSERT INTO magika_private.vinculos_workers_operacionais(worker_id,sessao_id,usuario_id,finalidade,valido_ate)
       VALUES('${worker}','${sessaoOperacional}','${usuario}','${finalidade}',now()+interval '${controle ? '4 hours' : '1 hour'}');`)
   const ambiente={SUPABASE_URL:gateway,SUPABASE_PUBLISHABLE_KEY:'sb_publishable_fixture_h1',
    WORKER_AUTH_EMAIL:conta.email,WORKER_AUTH_PASSWORD:conta.password,
    WORKER_OPERACIONAL_ID:worker,WORKER_BOT_ID:botOperacional,WORKER_SESSAO_ID:sessaoOperacional}
   if(whatsappLab){
    workersLab[finalidade]=ambiente
    continue
   }
   const cliente=await autenticarWorkerOperacional(ambiente,finalidade)
   try {
    const dedicado=finalidade==='notificacao'?cliente:clienteRpcWorkerOperacional(cliente,worker)
    const nome={notificacao:'reivindicar_notificacoes',inclusao:'reivindicar_inclusao_especifica_grupo_whatsapp',
      remocao:'reivindicar_remocao_especifica_grupo_whatsapp',criacao:'consultar_grupo_turma_worker'}[finalidade]
    const alvo=randomUUID()
    const args={p_worker_id:worker,...(finalidade==='criacao'?{p_turma_id:alvo}:
      finalidade==='notificacao'?{p_limite:1}:{p_operacao_id:alvo})}
    // Grupo/operacao inexistente: testar as RPCs sem reservar trabalho ou conectar transporte.
    const livre=await dedicado.rpc(nome,args)
    if(['inclusao','remocao'].includes(finalidade)) {
     assert.equal(livre.error?.code,'42501')
     assert.equal((await cliente.rpc(nome,args)).error?.code,'42501')
    } else {
     assert.equal(livre.error,null)
     assert.deepEqual(livre.data,finalidade==='criacao'?null:[])
    }
    if(!administrativo){
     if(finalidade==='notificacao')await homologarReinicioNotificacao({ambiente,psql})
     if(finalidade==='criacao')await homologarReinicioCriacao({ambiente,psql})
     if(['inclusao','remocao'].includes(finalidade))await homologarParticipacaoOperacional({ambiente,psql,finalidade})
    }
    if(operacoesAdministrativas&&finalidade==='criacao'){
     await homologarReinicioCriacao({ambiente,psql,fixture:operacoesAdministrativas.criacao})
    }
    if(operacoesAdministrativas&&finalidade==='inclusao'){
     const fixture=await operacoesAdministrativas.prepararInclusao()
     await homologarParticipacaoOperacional({ambiente,psql,finalidade,fixture})
     const renovacao=await operacoesAdministrativas.prepararRenovacao()
     await homologarParticipacaoOperacional({ambiente,psql,finalidade,fixture:renovacao})
     await operacoesAdministrativas.verificarRenovacao()
    }
    if(operacoesAdministrativas&&finalidade==='remocao'){
     const fixture=await operacoesAdministrativas.prepararRemocao()
     await homologarParticipacaoOperacional({ambiente,psql,finalidade,fixture})
     await operacoesAdministrativas.verificarRemocao(fixture)
    }
    if(somenteBackend&&!whatsappLab){
     const workerCurto=randomUUID()
     psql(`INSERT INTO magika_private.vinculos_workers_operacionais(worker_id,sessao_id,usuario_id,finalidade,valido_ate)
      VALUES('${workerCurto}','${sessaoOperacional}','${usuario}','${finalidade}',now()+interval '1 hour');`)
     cenariosAuth.push({conta,id:usuario,worker:workerCurto,rpc:'verificar_worker_operacional',
      args:{p_worker_id:workerCurto,p_bot_id:botOperacional,p_sessao_id:sessaoOperacional,p_finalidade:finalidade},
      validar:dados=>assert.equal(dados,true)})
    }
    psql(`UPDATE magika_private.vinculos_workers_operacionais SET revogado_em=coalesce(revogado_em,now()) WHERE worker_id='${worker}';`)
    assert.equal((await dedicado.rpc(nome,args)).error?.code,'42501')
   } finally { await encerrarClienteWorkerOperacional(cliente) }
  }
  if(somenteBackend&&!whatsappLab){
   const authCurto=base+'-auth-curto'
   subir(authCurto,imagemAuth,9999,{...envAuth,API_EXTERNAL_URL:`http://${authCurto}:9999`,GOTRUE_JWT_EXP:'12'})
   const origemAuth=porta(authCurto,9999)
   await aguardarHttp(origemAuth+'/health',authCurto)
   await verificarExpiracaoAuth({origemAuth,gateway,cenarios:cenariosAuth,post,controle:client,connectionString,
    interromperAuth:async executar=>{
     docker(['pause',authCurto])
     try { await executar() } finally { docker(['unpause',authCurto]) }
    },
    sessaoGoTrueExiste:sid=>{
     assert.match(sid,/^[0-9a-f-]{36}$/)
     return docker(['exec',container,'psql','-U','postgres','-d',bancoAuth,'-XAtq','-v','ON_ERROR_STOP=1','-c',
      `SELECT EXISTS(SELECT 1 FROM auth.sessions WHERE id='${sid}');`])==='t'
    }
   })
  }
  console.log('OK GoTrue/PostgREST: quatro vinculos dedicados, chamadas restritas e recusa apos revogacao')

  if(somenteBackend&&!whatsappLab)return
  if(operacoesAdministrativas)await operacoesAdministrativas.prepararFixturesVisuais()
  await writeFile(arquivo,JSON.stringify({url:`http://${api}`,host:gateway,contas,...(whatsappLab?{workersLab}:{})}),{mode:0o600})
  console.log('OK GoTrue e PostgREST reais: administrador e operador autenticados no backend descartável')
  console.log('APP_H1_DATASOURCE '+`http://${api}`)
  console.log('APP_H1_FIXTURES '+arquivo)
  if(controle){
   const pronto=join(controle,'pronto.tmp')
   await writeFile(pronto,JSON.stringify({arquivo,gateway,container,database}),{mode:0o600})
   await rename(pronto,join(controle,'pronto.json'))
   const limite=Date.now()+4*60*60*1000
   while(Date.now()<limite){
    const parar=await readFile(join(controle,'parar'),'utf8').catch(erro=>{
     if(erro.code==='ENOENT')return null
     throw erro
    })
    if(parar!==null)break
    await esperar(1000)
   }
   return
  }
  const duracao=Number(process.env.MAGIKA_APPSMITH_H1_SEGUNDOS||900)
  assert.ok(Number.isInteger(duracao)&&duracao>=1&&duracao<=3600)
  await new Promise(resolve=>{
   const terminar=()=>{clearTimeout(timer);process.off('SIGINT',terminar);process.off('SIGTERM',terminar);resolve()}
   const timer=setTimeout(terminar,duracao*1000)
   process.once('SIGINT',terminar)
   process.once('SIGTERM',terminar)
  })
 } finally {
  const falhas=[]
  for(const recurso of recursos.reverse()){
   try {recurso()} catch {falhas.push('recurso Docker')}
  }
  try {
   await Promise.all([rm(arquivo,{force:true}),rm(config,{force:true})])
   await rmdir(pasta)
   console.log('OK limpeza LAB arquivos de configuracao sinteticos')
  } catch {falhas.push('arquivos temporarios')}
  assert.equal(falhas.length,0,'Falha de limpeza do backend descartavel: '+falhas.join(', '))
 }
}
