import assert from 'node:assert/strict'
import { spawnSync } from 'node:child_process'
import { randomBytes } from 'node:crypto'
import { existsSync, readFileSync, readdirSync, writeFileSync } from 'node:fs'
import { join } from 'node:path'
import { tmpdir } from 'node:os'

const [repo,arquivoBackend,modo]=process.argv.slice(2)
assert.ok(modo===undefined||modo==='--somente-importacao')
assert.ok(repo && arquivoBackend,'Informe checkout Appsmith H1 e arquivo das contas sintéticas')
const git=spawnSync('git',['-C',repo,'branch','--show-current'],{encoding:'utf8',timeout:5000})
assert.equal(git.status,0)
const branch=git.stdout.trim()
assert.ok(['codex/homologacao-tecnica-h1','fix/m08-appsmith-mobile'].includes(branch),
 'Use a branch de homologacao ou a branch de correcoes do M08')
const container=process.env.MAGIKA_H1_APPSMITH_CONTAINER??'magika-appsmith-h1-runtime'
assert.match(container,/^magika-appsmith-h1-(runtime|[a-f0-9]{10})$/)
const porta=spawnSync('docker',['port',container,'80/tcp'],{encoding:'utf8',timeout:5000})
assert.equal(porta.status,0)
assert.match(porta.stdout.trim(),/^127\.0\.0\.1:\d+$/)
const appsmith='http://'+porta.stdout.trim()
const lerJson=arquivo=>JSON.parse(readFileSync(arquivo,'utf8'))
const backend=lerJson(arquivoBackend)
assert.match(backend.url,/^http:\/\/magika-app-h1-[a-f0-9]{10}-api$/)
assert.match(backend.host,/^http:\/\/127\.0\.0\.1:\d+$/)
const perfis=['administrador','operador']
for(const perfil of perfis){
 const conta=backend.contas[perfil]
 assert.match(conta.email,new RegExp('^'+perfil+'-[a-f0-9]+@example\\.com$'))
 assert.match(conta.password,/^[a-f0-9]{36}$/)
}

const sufixo=randomBytes(5).toString('hex')
const caminhoEditor=process.env.MAGIKA_H1_EDITOR_FIXTURE??join(tmpdir(),'magika-appsmith-h1-editor-fixture.json')
const editor=existsSync(caminhoEditor)?lerJson(caminhoEditor):{
 email:'editor-'+sufixo+'@example.com',password:randomBytes(20).toString('hex')+'A!',name:'Editor sintético H1',
 allowCollectingAnonymousData:'false',signupForNewsletter:'false'
}
assert.match(editor.email,/^editor-[a-f0-9]+@example\.com$/)
const cookies=new Map()
async function pedir(path,init={}){
 const resposta=await fetch(appsmith+path,{...init,redirect:'manual',signal:AbortSignal.timeout(22000),headers:{
  ...init.headers,Origin:appsmith,Referer:appsmith+'/',Cookie:[...cookies].map(([k,v])=>k+'='+v).join('; '),
  ...(cookies.has('XSRF-TOKEN')&&{'X-XSRF-TOKEN':cookies.get('XSRF-TOKEN')})
 }})
 for(const c of resposta.headers.getSetCookie()){
  const parte=c.split(';')[0], i=parte.indexOf('=')
  cookies.set(parte.slice(0,i),parte.slice(i+1))
 }
 return resposta
}
const perfilEditor=async()=>{
 const r=await pedir('/api/v1/users/me')
 assert.equal(r.status,200)
 return (await r.json()).data
}
if((await perfilEditor()).isEmptyInstance){
 await pedir('/api/v1/users/super',{method:'POST',body:new URLSearchParams(editor)})
 assert.equal((await perfilEditor()).email===editor.email,true,'Editor sintético não foi criado')
 writeFileSync(caminhoEditor,JSON.stringify(editor),{mode:0o600})
} else {
 await pedir('/api/v1/login',{method:'POST',body:new URLSearchParams({username:editor.email,password:editor.password})})
 assert.equal((await perfilEditor()).email===editor.email,true,'Editor sintético não autenticou')
}
const ws=await pedir('/api/v1/workspaces/home')
assert.equal(ws.status,200)
let workspace=(await ws.json()).data?.[0]?.id
if(!workspace){
 const criado=await pedir('/api/v1/workspaces',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({name:'Laboratório H1'})})
 assert.equal(criado.status,201)
 workspace=(await criado.json()).data?.id
}
assert.match(workspace,/^[a-f0-9]{24}$/)

const walk=dir=>readdirSync(dir,{withFileTypes:true}).flatMap(ent=>ent.isDirectory()?walk(join(dir,ent.name)):[join(dir,ent.name)])
const app=lerJson(join(repo,'application.json'))
const exportado={...lerJson(join(repo,'metadata.json')),exportedApplication:{...app,name:'Magika H1 Local '+sufixo,isPublic:false},
 pageList:[],actionList:[],actionCollectionList:[],datasourceList:[],customJSLibList:[],editModeTheme:lerJson(join(repo,'theme.json'))}
for(const {id:nome} of app.pages){
 const dir=join(repo,'pages',nome)
 const page=lerJson(join(dir,nome+'.json'))
 const widgets=walk(join(dir,'widgets')).filter(p=>p.endsWith('.json')).map(lerJson)
 const montar=pai=>{
  const filhos=widgets.filter(w=>w.parentId===pai.widgetId)
  if(filhos.length)pai.children=filhos.map(montar)
  return pai
 }
 const total=w=>1+(w.children??[]).reduce((s,x)=>s+total(x),0)
 const dsl=montar(page.unpublishedPage.layouts[0].dsl)
 assert.equal(total(dsl),widgets.length+1)
 exportado.pageList.push(page)
 for(const meta of walk(join(dir,'queries')).filter(p=>p.endsWith('metadata.json'))){
  const acao=lerJson(meta)
  const arquivo=join(meta,'..',acao.unpublishedAction.name+'.txt')
  if(existsSync(arquivo))acao.unpublishedAction.actionConfiguration.body=readFileSync(arquivo,'utf8')
  exportado.actionList.push(acao)
 }
 for(const meta of walk(join(dir,'jsobjects')).filter(p=>p.endsWith('metadata.json'))){
  const colecao=lerJson(meta)
  const arquivo=join(meta,'..',colecao.unpublishedCollection.name+'.js')
  colecao.unpublishedCollection.body=readFileSync(arquivo,'utf8')
  exportado.actionCollectionList.push(colecao)
 }
}
const conteudo=JSON.stringify(exportado)
 .replace(/https:\/\/[a-z0-9-]+\.supabase\.co(?=["/\\])/gi,backend.url)
 .replace(/sb_publishable_[a-zA-Z0-9_-]+/g,'sb_publishable_fixture_local_h1')
assert.doesNotMatch(conteudo,/https?:\/\/[a-z0-9-]+\.supabase\.co/i)
const form=new FormData()
form.append('file',new Blob([conteudo],{type:'application/json'}),'magika-h1-local.json')
const importado=await pedir('/api/v1/applications/import/'+workspace,{method:'POST',body:form})
assert.equal(importado.status,200,'Importação da aplicação descartável falhou')
const id=(await importado.json()).data.application.id
assert.match(id,/^[a-f0-9]{24}$/)
const publicado=await pedir('/api/v1/applications/publish/'+id,{method:'POST'})
assert.equal(publicado.status,200,'Falha ao publicar a cópia descartável no runtime local')
if(modo==='--somente-importacao'){
 console.log(id)
 process.exit(0)
}

const r=await pedir('/api/v1/actions?applicationId='+id)
assert.equal(r.status,200)
const acoes=(await r.json()).data
const executadas=new Set()
async function executar(nome,bindings,statusEsperado){
 const acao=acoes.find(x=>x.name===nome)
 assert.ok(acao,'Ação ausente: '+nome)
 assert.equal(acao.datasource.datasourceConfiguration.url,backend.url,'Origem divergente na ação '+nome)
 const partes=Object.entries(bindings).map(([chave,valor],i)=>({chave,valor,id:'k'+i}))
 const paramProperties=Object.fromEntries(partes.map(p=>[p.id,{datatype:p.chave.startsWith('JSON.stringify({')?'object':'string'}]))
 const parameterMap=Object.fromEntries(partes.map(p=>[p.chave,p.id]))
 const body=new FormData()
 body.append('executeActionDTO',JSON.stringify({actionId:acao.id,viewMode:true,paramProperties}))
 body.append('parameterMap',JSON.stringify(parameterMap))
 for(const p of partes)body.append(p.id,new Blob([p.valor],{type:'text/plain'}),p.id+'.txt')
 const resposta=await pedir('/api/v1/actions/execute',{method:'POST',body})
 assert.equal(resposta.status,200,'Executor Appsmith recusou ação '+nome)
 const resultado=(await resposta.json()).data
 const retorno=typeof resultado.body==='string' && !(nome==='Q_Config_Preview' && Number.parseInt(resultado.statusCode)===200)?JSON.parse(resultado.body):resultado.body
 const codigo=typeof retorno?.code==='string'&&/^[A-Z0-9]{5,12}$/.test(retorno.code)?' ('+retorno.code+')':''
 const restricao=typeof retorno?.message==='string'?retorno.message.match(/constraint "([a-z0-9_]+)"/)?.[1]:null
 assert.equal(Number.parseInt(resultado.statusCode),statusEsperado,'Resposta do backend da ação '+nome+codigo+(restricao?' '+restricao:''))
 executadas.add(nome)
 return retorno
}

const tokens={}
const usuarios={}
for(const perfil of perfis){
 const conta=backend.contas[perfil]
 const login=await executar('Q_Painel_Login',{'this.params.email':conta.email,'this.params.password':conta.password},200)
 assert.ok(typeof login.access_token==='string'&&login.access_token.split('.').length===3,'Auth não retornou uma sessão válida')
 tokens[perfil]=login.access_token
 usuarios[perfil]=login.user.id
 const snapshot=await executar('Q_Painel_Snapshot',{'this.params.accessToken':tokens[perfil]},200)
 assert.equal(snapshot.perfil,perfil)
 assert.deepEqual(['operacoes','indeterminadas','falhas_definitivas'].map(k=>snapshot.central_operacoes[k].length),[1,1,1])
 await executar('Q_Config_Usuarios',{'this.params.accessToken':tokens[perfil]},perfil==='administrador'?200:403)
 console.log('OK ações do Appsmith: login, Central e permissão de usuários para '+perfil)
}
const pedido=await executar('Q_Config_RestartSolicitar',{
 'this.params.accessToken':tokens.operador,'this.params.botId':'cc010000-0000-4000-8000-000000000001',
 'JSON.stringify(this.params.justificativa)':JSON.stringify('Ensaio sintético de autorização H1')
},200)
assert.match(pedido.id,/^[a-f0-9-]{36}$/)
const decidir=(token,status)=>executar('Q_Config_RestartDecidir',{
 'this.params.accessToken':token,'this.params.solicitacaoId':pedido.id,'this.params.aprovar':'false',
 'JSON.stringify(this.params.justificativa||"")':JSON.stringify('Recusa de fixture, sem reinício')
},status)
await decidir(tokens.operador,403)
const decisao=await decidir(tokens.administrador,200)
assert.equal(decisao.id,pedido.id)
assert.equal(decisao.status,'rejeitada')
console.log('OK ações do Appsmith: operador solicitou e só o administrador recusou o reinício sintético')

const telefone='+55819999'+String(randomBytes(3).readUIntBE(0,3)%100000).padStart(5,'0')
const botCampos={
 'JSON.stringify(this.params.nome)':'Bot sintético '+sufixo,
 'JSON.stringify(this.params.telefone)':telefone
}
const cadastrar=(token,status)=>executar('Q_Config_BotCadastro',{'this.params.accessToken':token,...botCampos},status)
await cadastrar(tokens.operador,403)
const bot=await cadastrar(tokens.administrador,200)
assert.match(bot.id,/^[a-f0-9-]{36}$/)
assert.equal(bot.habilitado_operacao,false)
const editar=(token,status)=>executar('Q_Config_BotEditar',{
 'this.params.accessToken':token,'this.params.botId':bot.id,...botCampos,
 'JSON.stringify(this.params.nome)':'Bot sintético editado '+sufixo
},status)
await editar(tokens.operador,403)
const atualizado=await editar(tokens.administrador,200)
assert.equal(atualizado.id,bot.id)
assert.equal(atualizado.nome,'Bot sintético editado '+sufixo)
console.log('OK ações do Appsmith: cadastro e edição de bot restritos ao administrador')

const adminToken=tokens.administrador
const operadorToken=tokens.operador
const botFixture='cc010000-0000-4000-8000-000000000001'
const contextoBot={'this.params.botId':botFixture}
const porPerfil=(nome,token,campos,status)=>executar(nome,{'this.params.accessToken':token,...campos},status)
for (const token of [adminToken,operadorToken]) {
 const lista=await porPerfil('Q_Config_RestartListar',token,{},200)
 assert.ok(lista.some(r=>r.id===pedido.id&&r.status==='rejeitada'))
 const sessoes=await porPerfil('Q_Config_BotSessoes',token,contextoBot,200)
 assert.ok(Array.isArray(sessoes))
 const bindingsPreferencias=branch==='codex/homologacao-tecnica-h1'
  ?{'JSON.stringify(this.params.tema)':'escuro','JSON.stringify(this.params.fonte)':'grande'}
  :{'this.params.tema':'escuro','this.params.fonte':'grande'}
 const preferencias=await porPerfil('Q_Config_PrefsSalvar',token,bindingsPreferencias,200)
 assert.equal(preferencias.tema,'escuro')
 assert.equal(preferencias.tamanho_fonte,'grande')
}

for (const [nome,campos] of [
 ['Q_Config_BotParametros',{...contextoBot,'this.params.limite':'5','this.params.intervalo':'60'}],
 ['Q_Config_GlobalParametros',{'JSON.stringify(this.params.idioma)':'pt-BR','JSON.stringify(this.params.fuso)':'America/Fortaleza'}]
]) {
 await porPerfil(nome,operadorToken,campos,403)
 assert.ok(await porPerfil(nome,adminToken,campos,200))
}
await porPerfil('Q_Config_AuditoriaAcessos',operadorToken,{},403)
assert.ok(Array.isArray(await porPerfil('Q_Config_AuditoriaAcessos',adminToken,{},200)))

const modelo=await porPerfil('Q_Config_Salvar',operadorToken,{
 'JSON.stringify({p_bot_id:this.params.botId,p_tipo:this.params.tipo,p_mensagem:this.params.mensagem,p_antecedencia:this.params.antecedencia})':
   JSON.stringify({p_bot_id:botFixture,p_tipo:'acesso_proximo_vencimento',p_mensagem:'Ola {nome_aluno}',p_antecedencia:3})
},200)
assert.match(modelo.id,/^[a-f0-9-]{36}$/)
const ativar={
 'JSON.stringify({p_configuracao_id:this.params.configId,p_ativo:this.params.ativo})':
   JSON.stringify({p_configuracao_id:modelo.id,p_ativo:false})
}
await porPerfil('Q_Config_Ativar',operadorToken,ativar,403)
assert.equal((await porPerfil('Q_Config_Ativar',adminToken,ativar,200)).ativo,false)
for(const token of [adminToken,operadorToken]) {
 assert.ok((await porPerfil('Q_Config_Bots',token,{},200)).some(b=>b.id===botFixture))
 assert.ok(await porPerfil('Q_Config_BotDetalhe',token,contextoBot,200))
 assert.ok(await porPerfil('Q_Config_Gerais',token,{},200))
 assert.ok(Array.isArray(await porPerfil('Q_Config_MinhasSessoes',token,{},200)))
 assert.equal((await porPerfil('Q_Config_Prefs',token,{},200)).tema,'escuro')
 assert.ok((await porPerfil('Q_Config_Listar',token,contextoBot,200)).some(c=>c.id===modelo.id))
 assert.ok(Array.isArray(await porPerfil('Q_Config_Historico',token,{
   'JSON.stringify({p_configuracao_id:this.params.configId,p_limite:20})':
     JSON.stringify({p_configuracao_id:modelo.id,p_limite:20})
 },200)))
 assert.ok(await porPerfil('Q_Config_Preview',token,{
   'JSON.stringify({p_mensagem:this.params.mensagem,p_variaveis:this.params.variaveis||{}})':
     JSON.stringify({p_mensagem:'Ola {nome_aluno}',p_variaveis:{nome_aluno:'Aluno fixture'}})
 },200))
}
await porPerfil('Q_Config_Auditoria',operadorToken,{},403)
assert.ok(Array.isArray(await porPerfil('Q_Config_Auditoria',adminToken,{},200)))
const gerais={'this.params.nome':'Magika H1 fixture','this.params.tema':'claro'}
await porPerfil('Q_Config_SalvarGerais',operadorToken,gerais,403)
assert.equal((await porPerfil('Q_Config_SalvarGerais',adminToken,gerais,200)).nome,gerais['this.params.nome'])

const alterarUsuario={
 'this.params.usuarioId':usuarios.operador,'JSON.stringify(this.params.perfil)':'operador',
 'this.params.ativo':'false','JSON.stringify(this.params.justificativa)':'Desativacao sintetica H1'
}
await porPerfil('Q_Config_UsuarioAlterar',operadorToken,alterarUsuario,403)
assert.ok(await porPerfil('Q_Config_UsuarioAlterar',adminToken,alterarUsuario,200))
await porPerfil('Q_Painel_Snapshot',operadorToken,{},403)
const configuracoes=acoes.map(a=>a.name).filter(nome=>nome.startsWith('Q_Config_')).sort()
assert.deepEqual([...executadas].filter(nome=>nome.startsWith('Q_Config_')).sort(),configuracoes)
console.log('OK '+configuracoes.length+' acoes de configuracao do Appsmith: permissoes e respostas REST no runtime')
