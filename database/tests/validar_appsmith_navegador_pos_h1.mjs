import assert from 'node:assert/strict'
import {readFileSync} from 'node:fs'
import {join} from 'node:path'
import {tmpdir} from 'node:os'
import {createRequire} from 'node:module'

const [base,id,arquivo,playwright,chrome,larguraSelecionada]=process.argv.slice(2)
assert.match(base,/^http:\/\/127\.0\.0\.1:\d+$/)
assert.match(id,/^[a-f0-9]{24}$/)
assert.ok(larguraSelecionada===undefined||['1366','390'].includes(larguraSelecionada))
const fixture=JSON.parse(readFileSync(arquivo,'utf8'))
assert.match(fixture.url,/^http:\/\/magika-app-h1-[a-f0-9]{10}-api$/)
assert.match(fixture.host,/^http:\/\/127\.0\.0\.1:\d+$/)
const editor=JSON.parse(readFileSync(process.env.MAGIKA_H1_EDITOR_FIXTURE??join(tmpdir(),'magika-appsmith-h1-editor-fixture.json'),'utf8'))
assert.match(editor.email,/^editor-[a-f0-9]+@example\.com$/)
const {chromium}=createRequire(import.meta.url)(playwright)
const browser=await chromium.launch({headless:true,executablePath:chrome})
const falhasTema=[]
const prepararPreferencia=async conta=>{
 const post=(path,body,headers={})=>fetch(fixture.host+path,{
  method:'POST',redirect:'error',signal:AbortSignal.timeout(5000),
  headers:{'Content-Type':'application/json',...headers},body:JSON.stringify(body)
 })
 const login=await post('/auth/v1/token?grant_type=password',conta)
 assert.equal(login.status,200,'Autenticacao da fixture de preferencias')
 const {access_token}=await login.json()
 const headers={Authorization:'Bearer '+access_token}
 const rpc='/rest/v1/rpc/crm_'
 const gravar=await post(rpc+'salvar_preferencias_pessoais',{p_tema:'claro',p_tamanho_fonte:'normal'},headers)
 assert.equal(gravar.status,200,'Preparacao das preferencias sinteticas')
 const consultar=await post(rpc+'consultar_preferencias_pessoais',{},headers)
 assert.equal(consultar.status,200)
 assert.equal((await consultar.json()).tema,'claro')
}
const novoContexto=async opcoes=>{
 const contexto=await browser.newContext({...opcoes,serviceWorkers:'block'})
 await contexto.route('**/*',async rota=>{
  const destino=new URL(rota.request().url())
  if(destino.origin===base)return rota.continue()
  if(destino.origin!==fixture.url||!destino.pathname.startsWith('/rest/v1/'))return rota.abort()
  // O navegador no host usa a porta publicada para chegar ao mesmo gateway
  // que o servidor Appsmith resolve pelo nome da rede Docker.
  const resposta=await rota.fetch({url:fixture.host+destino.pathname+destino.search,maxRedirects:0})
  return rota.fulfill({response:resposta})
 })
 return contexto
}
try {
 const contexto=await novoContexto()
 await contexto.request.get(base+'/api/v1/users/me')
 const csrf=(await contexto.cookies(base)).find(c=>c.name==='XSRF-TOKEN')?.value
 await contexto.request.post(base+'/api/v1/login',{
  form:{username:editor.email,password:editor.password},headers:{Origin:base,Referer:base+'/','X-XSRF-TOKEN':csrf},maxRedirects:0})
 const resposta=await contexto.request.get(base+'/api/v1/applications/view/'+id)
 assert.equal(resposta.status(),200,'Copia Appsmith local indisponivel')
 const info=(await resposta.json()).data
 const inicial=(info.pages??info.publishedPages).find(p=>p.isDefault)
 const url=base+'/app/'+info.slug+'/dashboard-'+inicial.id
 const storageState=await contexto.storageState()
 const obterWidget=async pagina=>{
  for(let i=0;i<80;i++){
   for(const frame of pagina.frames()){
    if(frame!==pagina.mainFrame()&&await frame.locator('[data-page="operations"]').count())return frame
   }
   await new Promise(r=>setTimeout(r,250))
  }
  throw Error('Widget protegido indisponivel')
 }
 for(const largura of larguraSelecionada?[Number(larguraSelecionada)]:[1366,390]){
  const mobile=largura===390
  for(const perfil of ['administrador','operador']){
   const conta=fixture.contas[perfil]
   assert.match(conta.email,new RegExp('^'+perfil+'-[a-f0-9]+@example\\.com$'))
   assert.match(conta.password,/^[a-f0-9]{36}$/)
   if(mobile)await prepararPreferencia(conta)
   const dimensoes={width:largura,height:844}
   const sessao=await novoContexto({storageState,viewport:dimensoes,screen:dimensoes,isMobile:mobile,hasTouch:mobile})
   try {
    const pagina=await sessao.newPage()
    const entrar=async(senha=conta.password)=>{
     await pagina.getByPlaceholder('seuemail@exemplo.com').pressSequentially(conta.email,{delay:35})
     await pagina.getByPlaceholder('Digite sua senha').pressSequentially(senha,{delay:35})
     await pagina.keyboard.press('Tab')
     await pagina.getByRole('button',{name:'Entrar',exact:true}).evaluate(el=>el.click())
     if(senha===conta.password)return obterWidget(pagina)
    }
    await pagina.goto(url)
    if(!mobile&&perfil==='operador'){
     await entrar(conta.password+'0')
     await pagina.getByText(/autenticar ou consultar o Dashboard/).waitFor({timeout:8000})
     assert.equal(await pagina.frameLocator('iframe').first().locator('[data-page="operations"]').count(),0)
     await pagina.reload()
     console.log('OK Appsmith 1366 operador: erro de autenticacao sem painel protegido')
    }
    let widget=await entrar()
    const abrir=async rota=>{
     const sidebar=widget.locator('#sidebar')
     const aberto=()=>sidebar.evaluate(el=>el.classList.contains('open'))
     if(mobile&&!(await aberto())){
      await widget.locator('#mobileMenu').click({timeout:5000})
     }
     const destino=sidebar.locator('[data-page="'+rota+'"]')
     await destino.click({timeout:5000})
     if(mobile&&rota==='courses'&&await aberto())await destino.click({timeout:5000})
    }
    await abrir('overview')
    const tema=widget.locator('body')
    const escuro=await tema.evaluate(el=>el.classList.contains('dark'))
    if(mobile){
     try {
      await abrir('settings')
      const menuSettings=widget.locator('#sidebar [data-page="settings"]')
      if(await menuSettings.getAttribute('aria-expanded')==='false')await abrir('settings')
      await abrir('settings-security')
      const preferencias=widget.locator('#cfgPrefTema')
      const salvarTema=widget.locator('[data-config-security="prefs"]')
      for(const escuroEsperado of [!escuro,escuro]){
       await preferencias.selectOption(escuroEsperado?'escuro':'claro',{timeout:8000})
       await salvarTema.click({timeout:8000})
       await widget.locator('body.dark').waitFor({state:escuroEsperado?'visible':'hidden',timeout:8000})
      }
      console.log('OK Appsmith '+largura+' '+perfil+': alternancia do tema pelas preferencias')
     } catch(erro){
      const falha=perfil+': '+erro.message.split('\n')[0]
      falhasTema.push(falha)
      console.error('FALHA Appsmith '+largura+' tema: '+falha)
     }
    } else {
     await widget.locator('#themeBtn').click({timeout:8000})
     await widget.locator('body.dark').waitFor({state:escuro?'hidden':'visible',timeout:8000})
     await widget.locator('#themeBtn').click({timeout:8000})
    }
    await abrir('courses')
    const nomeCurso='Curso visual '+largura+' '+perfil+' '+id.slice(-6)
    await widget.locator('#courseNew').click()
    const nome=widget.locator('#courseForm input[name="nome"]')
    await nome.fill(nomeCurso)
    await widget.locator('#courseSave').click()
    await widget.getByRole('heading',{name:nomeCurso,exact:true}).waitFor({timeout:12000})
    await widget.locator('#courseBackBreadcrumb').click()
    await widget.locator('#courseRefresh').click()
    await widget.getByRole('button',{name:nomeCurso,exact:true}).click({timeout:10000})
    await widget.locator('[data-course-tab="gerais"]').click()
    await nome.fill(nomeCurso+' editado')
    await widget.locator('#courseSave').click()
    await widget.getByRole('status').filter({hasText:/curso salvo/i}).waitFor({timeout:12000})
    await widget.locator('#courseBackBreadcrumb').click()
    await widget.locator('#courseRefresh').click()
    await widget.getByRole('button',{name:nomeCurso+' editado',exact:true}).waitFor({timeout:10000})
    console.log('OK Appsmith '+largura+' '+perfil+': formulario de curso e releitura na tabela')
    await abrir('operations')
    const fila=widget.getByRole('heading',{name:/Fila de inclus.es e remo..es/})
    await fila.waitFor({timeout:8000})
    const texto=await widget.locator('section').filter({has:fila}).innerText()
    for(const label of ['Tentativas esgotadas','Resultado indeterminado','Falha definitiva'])assert.ok(texto.includes(label))
    if(process.env.MAGIKA_H1_EVIDENCIAS_VISUAIS){
     await pagina.screenshot({path:join(process.env.MAGIKA_H1_EVIDENCIAS_VISUAIS,`central-${largura}-${perfil}.png`)})
    }
    await abrir('notifications')
    await widget.getByRole('heading',{name:/Notifica..es/}).first().waitFor({timeout:8000})
    if(!mobile){
     await abrir('settings')
     await widget.locator('#content [data-go="settings-notifications"]').click({timeout:8000})
     await widget.getByRole('heading',{name:/Notifica..es e prazos/}).waitFor({timeout:8000})
     await abrir('settings')
     await widget.locator('#content [data-go="settings-bots"]').click({timeout:8000})
     await widget.getByRole('heading',{name:'Bots WhatsApp',exact:true}).waitFor({timeout:8000})
     const cadastro=widget.getByRole('button',{name:'Cadastrar bot inativo',exact:true})
     await cadastro.waitFor({state:perfil==='administrador'?'visible':'hidden',timeout:8000})
     console.log('OK Appsmith '+largura+' '+perfil+': prazos, bots e restricao de cadastro')
    }
    await pagina.reload()
    widget=await obterWidget(pagina)
    await abrir('operations')
    await widget.getByRole('heading',{name:/Fila de inclus.es e remo..es/}).waitFor({timeout:8000})
    console.log('OK Appsmith '+largura+' '+perfil+': login, Central, notificacoes e recarga')
    const sessaoAntesLogout=await sessao.storageState({indexedDB:true})
    await widget.locator('#accountToggle').click({timeout:5000})
    pagina.once('dialog',dialog=>dialog.accept())
    await widget.locator('#accountLogout').click({timeout:5000})
    await pagina.getByPlaceholder('seuemail@exemplo.com').waitFor({timeout:10000})
    assert.equal(await pagina.frameLocator('iframe').first().locator('[data-page="operations"]').count(),0)
    const revogada=await novoContexto({storageState:sessaoAntesLogout,viewport:dimensoes})
    try {
     const recuperacao=await revogada.newPage()
     await recuperacao.goto(url)
     await recuperacao.getByPlaceholder('seuemail@exemplo.com').waitFor({timeout:12000})
    } finally {await revogada.close()}
    widget=await entrar()
    await abrir('operations')
    await widget.getByRole('heading',{name:/Fila de inclus.es e remo..es/}).waitFor({timeout:8000})
    console.log('OK Appsmith '+largura+' '+perfil+': logout e nova autenticacao')
   } finally {await sessao.close()}
  }
 }
 assert.deepEqual(falhasTema,[],'Tema mobile nao validado')
} finally {await browser.close()}
