import assert from 'node:assert/strict'
import {readFileSync} from 'node:fs'
import {join} from 'node:path'
import {tmpdir} from 'node:os'
import {createRequire} from 'node:module'

const [base,id,arquivo,playwright,chrome,larguraSelecionada]=process.argv.slice(2)
const administrativo=process.env.MAGIKA_H1_ADM_UI==='SIM'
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
const falhas=[]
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
   await prepararPreferencia(conta)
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
    const abrirMenu=async()=>{
     const menu=widget.locator('#mobileMenu')
     if(await menu.getAttribute('aria-expanded')==='false')await menu.tap({timeout:15000})
     assert.equal(await menu.getAttribute('aria-expanded'),'true')
    }
    const menuFechado=async()=>{
     assert.equal(await widget.locator('#mobileMenu').getAttribute('aria-expanded'),'false')
     await widget.locator('#sidebarBackdrop').waitFor({state:'hidden',timeout:5000})
    }
    const abrir=async rota=>{
     const sidebar=widget.locator('#sidebar')
     if(mobile)await abrirMenu()
     const submenu=sidebar.locator('[data-page="settings"]')
     if(rota.startsWith('settings-') && await submenu.getAttribute('aria-expanded')==='false'){
      if(mobile)await submenu.tap({timeout:5000})
      else await submenu.click({timeout:5000})
     }
     const destino=sidebar.locator(mobile&&rota==='settings'?'[data-settings-index]':'[data-page="'+rota+'"]')
     if(mobile){
      if(rota==='settings'&&await destino.isHidden())await sidebar.locator('[data-page="settings"]').tap({timeout:5000})
      await destino.tap({timeout:5000})
      await menuFechado()
     }else await destino.click({timeout:5000})
    }
    const captura=async(nome,alvo)=>{
     if(process.env.MAGIKA_H1_EVIDENCIAS_VISUAIS){
      if(alvo)await widget.locator('body').evaluate((body,seletor)=>{
       body.querySelector(seletor)?.scrollIntoView({block:'center',inline:'nearest'})
      },alvo)
      await pagina.screenshot({path:join(process.env.MAGIKA_H1_EVIDENCIAS_VISUAIS,`${nome}-${largura}-${perfil}.png`)})
     }
    }
    const confirmarTema=async escuro=>{
     await widget.locator('body.dark').waitFor({state:escuro?'visible':'hidden',timeout:8000})
     assert.equal(await widget.locator('#themeBtn').getAttribute('aria-pressed'),String(escuro))
    }
    const semTransbordamento=async()=>{
     if(mobile){
      const excesso=await widget.locator('.app').evaluate(el=>el.scrollWidth-el.clientWidth)
      assert.ok(excesso<=1,'Conteudo provoca rolagem horizontal na pagina: '+excesso+' px')
     }
    }
    const contraste=async seletor=>{
     const amostra=await widget.waitForFunction(seletor=>{
      const el=document.querySelector(seletor)
      if(!el||!getComputedStyle(el).color)return false
      const rgb=cor=>cor.match(/[\d.]+/g).map(Number)
      const luminancia=cor=>rgb(cor).slice(0,3).map(canal=>{
       const valor=canal/255
       return valor<=0.04045?valor/12.92:((valor+0.055)/1.055)**2.4
      }).reduce((soma,valor,i)=>soma+valor*[0.2126,0.7152,0.0722][i],0)
      let fundo=el
      while(fundo.parentElement && rgb(getComputedStyle(fundo).backgroundColor)[3]===0)fundo=fundo.parentElement
      const niveis=[luminancia(getComputedStyle(el).color),luminancia(getComputedStyle(fundo).backgroundColor)]
      return (Math.max(...niveis)+0.05)/(Math.min(...niveis)+0.05)
     },seletor,{timeout:5000})
     const razao=await amostra.jsonValue()
     await amostra.dispose()
     assert.ok(razao>=4.5,seletor+' com contraste de '+razao.toFixed(2)+':1')
    }
    const alternarTema=async()=>{
     const botao=widget.locator('#themeBtn')
     if(mobile)await botao.tap({timeout:8000})
     else await botao.click({timeout:8000})
    }
    await abrir('overview')
    if(mobile){
     await abrirMenu()
     const submenu=widget.locator('#sidebar [data-page="settings"]')
     if(await submenu.getAttribute('aria-expanded')==='true')await submenu.tap()
     for(const expandido of ['true','false','true']){
      await submenu.tap()
      assert.equal(await submenu.getAttribute('aria-expanded'),expandido)
      assert.equal(await widget.locator('#crumb').innerText(),'Visão geral')
     }
     await captura('menu')
     await widget.locator('#sidebarBackdrop').tap({position:{x:340,y:200},timeout:5000})
     await menuFechado()
     assert.equal(await widget.locator('#crumb').innerText(),'Visão geral')
     await abrirMenu()
     await widget.locator('#sidebarClose').tap({timeout:5000})
     await menuFechado()
     await abrir('settings')
     await widget.getByRole('heading',{name:'Central de Configurações',exact:true}).waitFor({timeout:8000})
     await abrir('overview')
     console.log('OK Appsmith '+largura+' '+perfil+': menu, fundo preservado, submenu e toque fora')
    }
    await confirmarTema(false)
    await alternarTema()
    await confirmarTema(true)
    if(mobile)await abrirMenu()
    await contraste('#sidebar [data-page="students"]')
    if(mobile){
     await captura('menu-escuro','#sidebarClose')
     await widget.locator('#sidebarClose').tap({timeout:5000})
     await menuFechado()
    }
    await abrir('settings-security')
    await widget.getByRole('heading',{name:'Sessões e segurança',exact:true}).waitFor({timeout:8000})
    await widget.getByText('Preferências e autorizações consultadas.',{exact:false}).waitFor({timeout:8000})
    const preferencias=widget.locator('#cfgPrefTema')
    await preferencias.waitFor({timeout:8000})
    await semTransbordamento()
    await contraste('#themeBtn')
    await contraste('#cfgPrefTema')
    assert.equal(await preferencias.inputValue(),'escuro')
    if(!mobile)await widget.locator('#sidebar [data-settings-index]').waitFor({state:'hidden',timeout:5000})
    await captura('preferencias-escuro','#cfgPrefTema')
    await preferencias.selectOption('claro',{timeout:8000})
    await widget.locator('[data-config-security="prefs"]').click({timeout:8000})
    await confirmarTema(false)
    await alternarTema()
    await confirmarTema(true)
    console.log('OK Appsmith '+largura+' '+perfil+': alternancia do tema pelo cabecalho e pelas preferencias')
    await abrir('courses')
    const nomeCurso='Curso visual '+largura+' '+perfil+' '+id.slice(-6)
    await widget.locator('#courseNew').click()
    const nome=widget.locator('#courseForm input[name="nome"]')
    await semTransbordamento()
    await contraste('#courseSave')
    await captura('curso-escuro','#courseForm input[name="nome"]')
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
    if(administrativo){
     const area=widget.locator('#admArea')
     const modal=widget.locator('#admDialog')
     const abrirFormulario=async nome=>{
      await area.getByRole('button',{name:nome,exact:true}).click({timeout:12000})
      await modal.waitFor({timeout:8000})
     }
     const confirmar=async()=>{
      await modal.getByRole('button',{name:'Confirmar'}).click({timeout:8000})
      await modal.waitFor({state:'hidden',timeout:12000}).catch(async erro=>{
       const estado=await modal.locator('#admErro').innerText()
       throw Error(estado||erro.message)
      })
     }
     const sufixo=largura+' '+perfil+' '+id.slice(-6)
     const alunoAdm='Aluno ADM '+sufixo
     await abrir('students')
     await abrirFormulario('Cadastrar aluno')
     await modal.getByLabel('Nome',{exact:true}).fill(alunoAdm)
     await modal.getByLabel('E-mail',{exact:true}).fill('adm-'+sufixo.replaceAll(' ','-')+'@example.com')
     const indiceTelefone=(Number(largura)===390?2:0)+(perfil==='operador'?1:0)
     const telefoneAdm='+55819'+String(Date.now()%10000000).padStart(7,'0')+indiceTelefone
     await modal.getByLabel(/telefone/i).fill(telefoneAdm)
     await captura('adm-aluno','#admTitulo')
     await confirmar()
     const editarAluno=area.getByRole('row').filter({hasText:alunoAdm})
     await editarAluno.getByRole('button',{name:'Editar'}).click({timeout:12000})
     await modal.getByLabel('Nome',{exact:true}).fill(alunoAdm+' editado')
     await confirmar()
     await area.getByText(alunoAdm+' editado',{exact:true}).waitFor({timeout:12000})
     await abrir('courses')
     await abrirFormulario('Cadastrar turma')
     const turmaAdm='Turma ADM '+sufixo
     await modal.getByLabel('Nome',{exact:true}).fill(turmaAdm)
     const seletorCurso=modal.locator('label').filter({hasText:/^Curso/}).locator('select')
     try {
      await seletorCurso.waitFor({timeout:12000})
      await seletorCurso.selectOption({label:nomeCurso+' editado'},{timeout:12000})
     } catch (erro) {
      console.error('DIAGNOSTICO ADM03: curso esperado',nomeCurso+' editado')
      console.error('DIAGNOSTICO ADM03: seletores',await seletorCurso.count())
      console.error('DIAGNOSTICO ADM03: opcoes',await modal.locator('select option').allTextContents())
      console.error('DIAGNOSTICO ADM03: campos',await modal.locator('label').allTextContents())
      throw erro
     }
     await modal.locator('[name="inicio_local"]').fill('2027-08-01T18:00')
     await captura('adm-turma','#admTitulo')
     await confirmar()
     await area.getByRole('row').filter({hasText:turmaAdm}).getByRole('button',{name:'Editar'}).click({timeout:12000})
     await modal.getByLabel('Nome',{exact:true}).fill(turmaAdm+' editada')
     await confirmar()
     await area.getByText(turmaAdm+' editada',{exact:true}).waitFor({timeout:12000})
     await abrir('payments')
     await abrirFormulario('Registrar pagamento')
     await modal.locator('label').filter({hasText:/^Aluno/}).locator('select').selectOption({
      label:alunoAdm+' editado · adm-'+sufixo.replaceAll(' ','-')+'@example.com'
     })
     const produto=modal.locator('label').filter({hasText:/^Produto/}).locator('select')
     const opcao=(await produto.locator('option').allTextContents()).find(n=>n.startsWith('ADM M08 '))
     assert.ok(opcao,'Produto sintético compartilhado indisponível')
     await produto.selectOption({label:opcao})
     const referencia='PG-'+sufixo.toUpperCase()
     await modal.getByLabel('Referência do pagamento').fill(referencia)
     await captura('adm-pagamento','#admTitulo')
     await confirmar()
     const pagamento=area.getByRole('row').filter({hasText:referencia})
     await pagamento.getByText('pendente',{exact:true}).waitFor({timeout:12000})
     const aprovar=pagamento.getByRole('button',{name:'Aprovar',exact:true})
     if(perfil==='administrador'){
      await aprovar.click({timeout:12000})
      await modal.getByRole('heading',{name:'Aprovar pagamento'}).waitFor()
      await confirmar()
      await pagamento.getByText('aprovado',{exact:true}).waitFor({timeout:12000})
     }else assert.equal(await aprovar.count(),0)
     await abrir('access')
     const matricula=area.getByRole('row').filter({hasText:alunoAdm+' editado'})
     await matricula.getByText(perfil==='administrador'?'ativa':'solicitada',{exact:true}).waitFor({timeout:12000})
     assert.equal(await matricula.getByRole('button',{name:'Ativar matrícula'}).count(),0)
     const legado=area.getByRole('row').filter({hasText:'Fixture ativação '+largura+' '+perfil})
     await legado.waitFor({timeout:12000})
     const ativar=legado.getByRole('button',{name:'Ativar matrícula'})
     if(perfil==='administrador'){
      await ativar.click()
      await modal.getByLabel('Justificativa').fill('Ativação de matrícula legada sintética')
      await captura('adm-ativacao','#admTitulo')
      await confirmar()
      await legado.getByText('ativa',{exact:true}).waitFor({timeout:12000})
     }else assert.equal(await ativar.count(),0)
     await abrir('operations')
     await abrirFormulario('Solicitar remoção')
     const participacao=modal.locator('label').filter({hasText:/^Aluno, turma e grupo/}).locator('select')
     const vinculo=(await participacao.locator('option').allTextContents()).find(n=>n.startsWith('Fixture remoção '+largura+' '+perfil+' ·'))
     assert.ok(vinculo,'Participação sintética elegível indisponível')
     await participacao.selectOption({label:vinculo})
     await modal.getByLabel('Justificativa').fill('Solicitação sintética por acesso vencido')
     await captura('adm-remocao','#admTitulo')
     await confirmar()
     await area.getByRole('row').filter({hasText:'Fixture remoção '+largura+' '+perfil})
      .getByText('pendente',{exact:true}).waitFor({timeout:12000})
     console.log('OK Appsmith '+largura+' '+perfil+': contratos e formulários administrativos disponíveis e persistentes')
    }
    await abrir('operations')
    const fila=widget.getByRole('heading',{name:/Fila de inclus.es e remo..es/})
    await fila.waitFor({timeout:8000})
    const texto=await widget.locator('section').filter({has:fila}).innerText()
    for(const label of ['Tentativas esgotadas','Resultado indeterminado','Falha definitiva'])assert.ok(texto.includes(label))
    await semTransbordamento()
    await contraste('.table-scroll th')
    await contraste('.table-scroll td')
    await captura('central-escuro','#content h1')
    await abrir('notifications')
    await widget.getByRole('heading',{name:/Notifica..es/}).first().waitFor({timeout:8000})
    await abrir('settings')
    await widget.locator('#content [data-go="settings-notifications"]').click({timeout:8000})
    await widget.getByRole('heading',{name:/Notifica..es e prazos/}).waitFor({timeout:8000})
    await abrir('settings')
    await widget.locator('#content [data-go="settings-bots"]').click({timeout:8000})
    await widget.getByRole('heading',{name:'Bots WhatsApp',exact:true}).waitFor({timeout:8000})
    const cadastro=widget.getByRole('button',{name:'Cadastrar bot inativo',exact:true})
    await cadastro.waitFor({state:perfil==='administrador'?'visible':'hidden',timeout:8000})
    console.log('OK Appsmith '+largura+' '+perfil+': prazos, bots e restricao de cadastro')
    await pagina.reload()
    widget=await obterWidget(pagina)
    await confirmarTema(true)
    if(mobile)await menuFechado()
    await abrir('operations')
    try {
 await widget.getByRole('heading',{name:/Fila de inclus.es e remo..es/}).waitFor({timeout:8000})
} catch(erro) {
 console.error('DIAGNOSTICO F5:',largura,perfil)
 console.error('TITULOS:',await widget.getByRole('heading').allTextContents().catch(()=>[]))
 console.error('MENU:',await widget.locator('#sidebar [data-page="operations"]').evaluate(el=>({texto:el.textContent,classe:el.className,selecionado:el.getAttribute('aria-selected')})).catch(()=>null))
 console.error('CONTEUDO:',await widget.locator('#content').innerText({timeout:3000}).then(t=>t.slice(0,1500)).catch(()=>''))
 await captura('falha-recuperacao-central')
 throw erro
}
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
    await confirmarTema(true)
    await abrir('operations')
    try {
 await widget.getByRole('heading',{name:/Fila de inclus.es e remo..es/}).waitFor({timeout:8000})
} catch(erro) {
 console.error('DIAGNOSTICO F5:',largura,perfil)
 console.error('TITULOS:',await widget.getByRole('heading').allTextContents().catch(()=>[]))
 console.error('MENU:',await widget.locator('#sidebar [data-page="operations"]').evaluate(el=>({texto:el.textContent,classe:el.className,selecionado:el.getAttribute('aria-selected')})).catch(()=>null))
 console.error('CONTEUDO:',await widget.locator('#content').innerText({timeout:3000}).then(t=>t.slice(0,1500)).catch(()=>''))
 await captura('falha-recuperacao-central')
 throw erro
}
    await alternarTema()
    await confirmarTema(false)
    await captura('central-claro')
    console.log('OK Appsmith '+largura+' '+perfil+': preferencia preservada apos recarga, logout e nova autenticacao')
   } catch(erro){
    falhas.push(largura+' '+perfil+': '+erro.message.split('\n')[0])
    console.error(erro)
   } finally {await sessao.close()}
  }
 }
 assert.deepEqual(falhas,[],'Falhas no ensaio visual')
} finally {await browser.close()}
