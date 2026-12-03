import assert from 'node:assert/strict'
import {readFileSync} from 'node:fs'
import {join} from 'node:path'
import {tmpdir} from 'node:os'
import {createRequire} from 'node:module'

const [base,id,arquivo,playwright,chrome]=process.argv.slice(2)
assert.match(base,/^http:\/\/127\.0\.0\.1:\d+$/)
assert.match(id,/^[a-f0-9]{24}$/)
const fixture=JSON.parse(readFileSync(arquivo,'utf8'))
assert.match(fixture.url,/^http:\/\/magika-app-h1-[a-f0-9]{10}-api$/)
assert.match(fixture.host,/^http:\/\/127\.0\.0\.1:\d+$/)
const editor=JSON.parse(readFileSync(join(tmpdir(),'magika-appsmith-h1-editor-fixture.json'),'utf8'))
assert.match(editor.email,/^editor-[a-f0-9]+@example\.com$/)
const {chromium}=createRequire(import.meta.url)(playwright)
const browser=await chromium.launch({headless:true,executablePath:chrome})
try {
 const contexto=await browser.newContext()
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
 for(const largura of [1366,390]){
  const mobile=largura===390
  for(const perfil of ['administrador','operador']){
   const conta=fixture.contas[perfil]
   assert.match(conta.email,new RegExp('^'+perfil+'-[a-f0-9]+@example\\.com$'))
   assert.match(conta.password,/^[a-f0-9]{36}$/)
   const dimensoes={width:largura,height:844}
   const sessao=await browser.newContext({storageState,viewport:dimensoes,screen:dimensoes,isMobile:mobile,hasTouch:mobile})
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
     if(mobile&&!(await widget.locator('#sidebar').evaluate(el=>el.classList.contains('open')))){
      await widget.locator('#mobileMenu').click({timeout:5000})
     }
     await widget.locator('#sidebar [data-page="'+rota+'"]').click({timeout:5000})
    }
    await abrir('overview')
    await abrir('operations')
    const fila=widget.getByRole('heading',{name:/Fila de inclus.es e remo..es/})
    await fila.waitFor({timeout:8000})
    const texto=await widget.locator('section').filter({has:fila}).innerText()
    for(const label of ['Tentativas esgotadas','Resultado indeterminado','Falha definitiva'])assert.ok(texto.includes(label))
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
    const revogada=await browser.newContext({storageState:sessaoAntesLogout,viewport:dimensoes})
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
} finally {await browser.close()}
