import assert from 'node:assert/strict'
import { spawn } from 'node:child_process'
import { randomUUID, randomBytes } from 'node:crypto'
import { mkdtemp, mkdir, rm } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { criarJournalNotificacao } from '../../src/journalNotificacao.js'
import { once } from 'node:events'
import { createServer } from 'node:http'
import { setTimeout as esperar } from 'node:timers/promises'
import { fileURLToPath } from 'node:url'

const worker = fileURLToPath(new URL('../../src/worker.js', import.meta.url))
const moduloFixture = 'data:text/javascript,'+encodeURIComponent(`
 export function createWhatsApp() {
  const pendentes = new Map()
  return {start(){},async stop(){},async waitOpen(){},isOpen(){return true},socket(){
   return {
    user:{id:'5581999900160@s.whatsapp.net'},
    async groupMetadata(jid) {
     return {id:jid,addressingMode:'pn',size:1,participants:[
      {id:'5581999900160@s.whatsapp.net',admin:process.env.FIXTURE_GRUPO_AUTORIZADO==='SIM'?'admin':null}
     ]}
    },
    async onWhatsApp(numero) {
     if(process.env.FIXTURE_RESOLUCAO_FALHA==='SIM') throw new Error('Consulta temporariamente indisponivel')
     return [{exists:true,jid:numero+'@s.whatsapp.net'}]
    },
    async waitForMessage(id, timeout) {
     return new Promise((resolve, reject) => {
      const timer = setTimeout(() => {
       pendentes.delete(id)
       reject(new Error('Timeout ACK simulado'))
      }, timeout)
      pendentes.set(id, ack => {
       clearTimeout(timer)
       pendentes.delete(id)
       resolve(ack)
      })
     })
    },
    async sendMessage(jid, conteudo, opcoes) {
     if(process.env.FIXTURE_PARAR_ANTES_ENVIO==='SIM') await new Promise(()=>{})
     const {origin,hostname} = new URL(process.env.FIXTURE_TRANSPORTE_URL)
     if(hostname!=='127.0.0.1') throw new Error('Somente loopback')
     const r=await fetch(origin,{method:'POST',headers:{'x-fixture-message-id':opcoes.messageId,'x-fixture-jid':jid},
      signal:AbortSignal.timeout(Number(process.env.FIXTURE_TIMEOUT_MS||5000))})
     const retorno = await r.json()
     if (r.ok && retorno?.key?.id === opcoes.messageId &&
         retorno?.key?.remoteJid === jid && jid.endsWith('@g.us')) {
      pendentes.get(opcoes.messageId)?.({
       tag: 'ack',
       attrs: {class: 'message', from: jid, id: opcoes.messageId}
      })
     }
     return retorno
    }
   }
  }}
 }
`)
const isolador = 'data:text/javascript,'+encodeURIComponent(`
 import {registerHooks} from 'node:module'
 const fetchOriginal = globalThis.fetch
 globalThis.fetch = (input, options) => {
  const url = new URL(typeof input === 'string' || input instanceof URL ? input : input.url)
  if (process.env.FIXTURE_ACEITE_INDISPONIVEL === 'SIM' &&
      url.hostname === '127.0.0.1' && url.pathname === '/rest/v1/rpc/registrar_aceite_comunicado') {
   return Promise.resolve(new Response(JSON.stringify({code:'PGRST202',message:'RPC indisponível no ensaio'}), {
    status:404,headers:{'content-type':'application/json'}
   }))
  }
  return fetchOriginal(input, options)
 }
 registerHooks({resolve(id,ctx,next){
  if(id==='./whatsapp.js') return {url:${JSON.stringify(moduloFixture)},shortCircuit:true}
  if(id==='@whiskeysockets/baileys') throw new Error('Transporte real bloqueado')
  return next(id,ctx)
 }})
`)

export async function homologarReinicioNotificacao({ ambiente, psql }) {
 assert.equal(new URL(ambiente.SUPABASE_URL).hostname,'127.0.0.1')
 const pasta=await mkdtemp(join(tmpdir(),'magika-notificacao-integrada-'))
 const diretorio=join(pasta,'journal'),diretorioAuth=join(pasta,'auth'),chave=randomBytes(32).toString('hex')
 await mkdir(diretorio);await mkdir(diretorioAuth)
 const journal=await criarJournalNotificacao({diretorio,diretorioAuth,chave,ambiente:'PRODUCAO'})
 const aluno=randomUUID(), notificacao=randomUUID()
 psql(`CREATE TABLE magika_private.fixture_envios_h1 (id uuid PRIMARY KEY, notificacao_id uuid NOT NULL);
   INSERT INTO public.alunos(id,nome,telefone) VALUES('${aluno}','Aluno H1 envio','+5581999900169');
   INSERT INTO public.notificacoes(id,aluno_id,tipo,canal,status,chave_evento,mensagem)
     VALUES('${notificacao}','${aluno}','mensagem_manual','whatsapp','pendente','${notificacao}','Fixture H1');`)
 const estado=(id=notificacao)=>psql(`SELECT status||':'||tentativas||':'||(envio_iniciado_em IS NOT NULL)::text
   FROM public.notificacoes WHERE id='${id}';`)
 const efeitos=()=>psql('SELECT count(*) FROM magika_private.fixture_envios_h1;')
 let filho
 let persistir = true
 let respostaLocal = false
 let modoResposta = 'normal'
 let esperado = notificacao
 let falhaTransporte
 let grupoAlvo
 const server=createServer(async (req,res)=>{
  try {
   assert.equal(req.method,'POST')
   assert.equal(persistir,true,'Reinicio tentou duplicar o envio externo')
   assert.equal(estado(esperado),respostaLocal?'processando:1:true':'processando:2:true')
   assert.equal(psql(`SELECT tentativa FROM magika_private.tentativas_notificacao WHERE notificacao_id='${esperado}' AND retorno_local IS NULL`),respostaLocal?'1':'2')
   const tentativa=JSON.parse(psql(`SELECT row_to_json(t) FROM magika_private.tentativas_notificacao t WHERE notificacao_id='${esperado}'`))
   assert.match(tentativa.referencia_transporte,/^[A-F0-9]{32}$/)
   assert.equal(req.headers['x-fixture-message-id'],tentativa.referencia_transporte)
   if(grupoAlvo) assert.equal(req.headers['x-fixture-jid'],grupoAlvo)
   assert.equal((await journal.ler(tentativa.id,'preparada')).messageId,tentativa.referencia_transporte)
   assert.equal(psql(`SELECT count(*) FROM magika_private.evidencias_notificacao WHERE tentativa_id='${tentativa.id}' AND fase='preparada'`),'1')
   psql(`INSERT INTO magika_private.fixture_envios_h1 VALUES('${randomUUID()}','${esperado}');`)
   if(respostaLocal){
    if(modoResposta==='timeout')return
    if(modoResposta==='desconexao'){res.destroy();return}
    const id=modoResposta==='divergente'?'FIXTURE-DIVERGENTE':tentativa.referencia_transporte
    res.setHeader('content-type','application/json')
    res.end(JSON.stringify({key:{id,...(grupoAlvo?{remoteJid:grupoAlvo}:{})}}))
    return
   }
   // Interrompe depois da gravação do efeito e antes do retorno externo.
   filho.kill('SIGKILL')
   res.destroy()
  } catch (erro) {
   falhaTransporte=erro
   res.writeHead(500).end('{}')
  }
 })
 server.listen(0,'127.0.0.1')
 await once(server,'listening')
 const iniciar=(temporaria,pararAntesEnvio=false,config={})=>{
  filho=spawn(process.execPath,['--import',isolador,worker],{
   stdio:['ignore','pipe','pipe'],
   env:{SystemRoot:process.env.SystemRoot,...ambiente,WORKER_MODE:'PRODUCAO',
    WORKER_CONFIRMA_PRODUCAO:'SIM',WORKER_LIMIT:'1',WORKER_INTERVALO_SEG:'5',
    WA_AUTH_DIR:diretorioAuth,WA_NOTIFICACAO_JOURNAL_DIR:diretorio,WA_NOTIFICACAO_JOURNAL_HMAC:chave,
    FIXTURE_RESOLUCAO_FALHA:temporaria?'SIM':'NAO',
    FIXTURE_PARAR_ANTES_ENVIO:pararAntesEnvio?'SIM':'NAO',
    FIXTURE_TIMEOUT_MS:modoResposta==='timeout'?'1500':'5000',
    FIXTURE_TRANSPORTE_URL:'http://127.0.0.1:'+server.address().port,...config}
  })
  filho.stdout.resume()
  filho.stderr.resume()
  const processo=filho
  const timeout=setTimeout(()=>processo.kill('SIGKILL'),10000)
  return once(processo,'close').finally(()=>clearTimeout(timeout))
 }
 const aguardarEstado=async (esperado,id)=>{
  for(let i=0;i<50;i++){
   if(estado(id)===esperado)return
   if(falhaTransporte)throw falhaTransporte
   await esperar(100)
  }
  assert.equal(estado(id),esperado)
 }
 try {
  let fim=iniciar(true)
  await aguardarEstado('falha:1:false')
  filho.kill('SIGINT')
  await fim
  assert.equal(efeitos(),'0')
  psql(`UPDATE public.notificacoes SET agendada_para=now()-interval '1 second' WHERE id='${notificacao}';`)
  fim=iniciar(false)
  await aguardarEstado('processando:2:true')
  for(let i=0;i<50 && efeitos()==='0';i++){
   if(falhaTransporte)throw falhaTransporte
   await esperar(100)
  }
  assert.equal(efeitos(),'1')
  await fim
  persistir=false
  psql(`UPDATE public.notificacoes SET lease_expires_at=now()-interval '1 second' WHERE id='${notificacao}';`)
  fim=iniciar(false)
  await aguardarEstado('resultado_indeterminado:2:true')
  filho.kill('SIGINT')
  await fim
  if(falhaTransporte)throw falhaTransporte
  assert.equal(efeitos(),'1')
  assert.equal(psql(`SELECT retorno_local FROM magika_private.tentativas_notificacao WHERE notificacao_id='${notificacao}'`),'indeterminado')
  console.log('OK processo operacional de notificacao: falha temporaria, reinicio apos efeito e nenhuma duplicidade')
  const antesEnvio=randomUUID()
  psql(`INSERT INTO public.notificacoes(id,aluno_id,tipo,canal,status,chave_evento,mensagem)
    VALUES('${antesEnvio}','${aluno}','mensagem_manual','whatsapp','pendente','${antesEnvio}','Fixture H1 antes do transporte');`)
  fim=iniciar(false,true)
  await aguardarEstado('processando:1:true',antesEnvio)
  filho.kill('SIGKILL')
  await fim
  psql(`UPDATE public.notificacoes SET lease_expires_at=now()-interval '1 second' WHERE id='${antesEnvio}';`)
  fim=iniciar(false)
  await aguardarEstado('resultado_indeterminado:1:true',antesEnvio)
  filho.kill('SIGINT')
  await fim
  if(falhaTransporte)throw falhaTransporte
  assert.equal(efeitos(),'1')
  console.log('OK notificacao: queda apos COMMIT e antes do transporte preservou indeterminacao sem reenvio')
  respostaLocal=true; persistir=true
  const incertas=[]
  for(const resposta of ['timeout','desconexao','divergente']){
   modoResposta=resposta
   esperado=randomUUID()
   incertas.push(esperado)
   const antes=Number(efeitos())
   psql(`INSERT INTO public.notificacoes(id,aluno_id,tipo,canal,status,chave_evento,mensagem)
     VALUES('${esperado}','${aluno}','mensagem_manual','whatsapp','pendente','${esperado}','Fixture resposta incerta');`)
   fim=iniciar(false)
   await aguardarEstado('resultado_indeterminado:1:true',esperado)
   filho.kill('SIGINT'); await fim
   if(falhaTransporte)throw falhaTransporte
   assert.equal(Number(efeitos()),antes+1)
   assert.equal(psql(`SELECT e.fase FROM magika_private.evidencias_notificacao e
     JOIN magika_private.tentativas_notificacao t ON t.id=e.tentativa_id WHERE t.notificacao_id='${esperado}'`),'preparada')
  }
  modoResposta='normal'
  const antesDoRetorno=Number(efeitos())
  esperado=randomUUID()
  psql(`INSERT INTO public.notificacoes(id,aluno_id,tipo,canal,status,chave_evento,mensagem) VALUES('${esperado}','${aluno}','mensagem_manual','whatsapp','pendente','${esperado}','Fixture retorno local');`)
  fim=iniciar(false)
  await aguardarEstado('enviada:1:true',esperado)
  filho.kill('SIGINT'); await fim
  if(falhaTransporte)throw falhaTransporte
  const retorno=JSON.parse(psql(`SELECT row_to_json(t) FROM magika_private.tentativas_notificacao t WHERE notificacao_id='${esperado}'`))
  assert.equal(retorno.retorno_local,'retorno_registrado')
  assert.equal(retorno.identificador_externo,retorno.referencia_transporte)
  assert.equal((await journal.ler(retorno.id,'retorno_local')).messageId,retorno.referencia_transporte)
  assert.equal(psql(`SELECT count(*) FROM magika_private.evidencias_notificacao WHERE tentativa_id='${retorno.id}' AND classificacao='nao_conclusiva'`),'2')
  assert.equal(Number(efeitos()),antesDoRetorno+1)
  for(const id of incertas)assert.equal(estado(id),'resultado_indeterminado:1:true')
  console.log('OK transporte simulado: timeout, conexão interrompida e retorno divergente em quarentena após reconexão')
  console.log('OK notificacao: retorno local correlacionado persistido antes da confirmacao SQL')
  const turma=randomUUID(), curso=randomUUID(), grupo=randomUUID(), sessao=randomUUID(), sessaoOperador=randomUUID()
  const admin=psql("SELECT usuario_id FROM magika_private.usuarios_perfis WHERE perfil='administrador' AND ativo")
  const operador=psql("SELECT usuario_id FROM magika_private.usuarios_perfis WHERE perfil='operador' AND ativo ORDER BY usuario_id LIMIT 1")
  assert.match(admin,/^[0-9a-f-]{36}$/)
  assert.match(operador,/^[0-9a-f-]{36}$/)
  grupoAlvo='120363000000777072@g.us'
  psql(`INSERT INTO auth.sessions(id,user_id,aal) VALUES('${sessao}','${admin}','aal1'),('${sessaoOperador}','${operador}','aal1');
   INSERT INTO public.cursos(id,nome,formato) VALUES('${curso}','Fixture comunicado','turma');
   INSERT INTO public.turmas(id,curso_id,nome,data_inicio,data_fim,status,inicio_em,fuso_horario)
     VALUES('${turma}','${curso}','Fixture comunicado',current_date,current_date+30,'ativa',now(),'America/Recife');
   INSERT INTO public.grupos_whatsapp(id,nome,whatsapp_group_id,ativo,autorizado,disponivel_no_whatsapp,modo_operacao)
     VALUES('${grupo}','Fixture comunicado','${grupoAlvo}',true,true,true,'operacao_controlada');
   INSERT INTO public.turmas_grupos_whatsapp(turma_id,grupo_whatsapp_id,ativo) VALUES('${turma}','${grupo}',true);
   DO $$ BEGIN
     BEGIN
       INSERT INTO public.notificacoes(tipo,canal,chave_evento,aluno_id,mensagem,destinatario_tipo,turma_destinataria_id,grupo_id,modelo_comunicado,solicitado_por)
       VALUES('mensagem_manual','whatsapp','fixture-financeira','${aluno}','Informação financeira','GRUPO','${turma}','${grupo}','homologacao_f07b','${admin}');
       RAISE EXCEPTION 'Conteúdo financeiro aceito';
     EXCEPTION WHEN invalid_parameter_value OR check_violation THEN NULL; END;
     PERFORM set_config('request.jwt.claims',jsonb_build_object('sub','${operador}','role','authenticated',
       'session_id','${sessaoOperador}','exp',extract(epoch from now()+interval '1 hour')::bigint)::text,true);
     SET LOCAL ROLE authenticated;
     BEGIN PERFORM public.enfileirar_comunicado_turma('${turma}','homologacao_f07b',gen_random_uuid());
       RAISE EXCEPTION 'Operador autorizado indevidamente'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
     RESET ROLE;
   END $$;`)
  const criarComunicado=(pedido, turmaAlvo=turma, modelo='homologacao_f07b')=>psql(`
    BEGIN;
    SELECT set_config('request.jwt.claims',jsonb_build_object('sub','${admin}','role','authenticated',
      'session_id','${sessao}','exp',extract(epoch from now()+interval '1 hour')::bigint)::text,true) IS NOT NULL AS jwt_configurado \\gset
    SET LOCAL ROLE authenticated;
    SELECT public.enfileirar_comunicado_turma('${turmaAlvo}','${modelo}','${pedido}');
    COMMIT;`)
  assert.throws(()=>criarComunicado(randomUUID(),randomUUID()), /sem grupo WhatsApp autorizado/)
  assert.throws(()=>criarComunicado(randomUUID(),turma,'texto_financeiro'), /Modelo coletivo/)
  const pedido=randomUUID()
  esperado=criarComunicado(pedido)
  assert.equal(criarComunicado(pedido),esperado)
  const execucao=(id=esperado,autorizado=true)=>({MAGIKA_COMUNICADO_ALVO:id,FIXTURE_GRUPO_AUTORIZADO:autorizado?'SIM':'NAO'})
  const antesGrupo=Number(efeitos())
  await iniciar(false,false,execucao(esperado,false))
  assert.equal(estado(esperado),'falha:1:false')
  assert.equal(Number(efeitos()),antesGrupo)
  psql(`UPDATE public.notificacoes SET agendada_para=now()-interval '1 second' WHERE id='${esperado}';
    UPDATE public.turmas_grupos_whatsapp SET ativo=false WHERE turma_id='${turma}';`)
  await iniciar(false,false,execucao())
  assert.equal(estado(esperado),'falha:2:false')
  assert.equal(Number(efeitos()),antesGrupo)
  psql(`UPDATE public.turmas_grupos_whatsapp SET ativo=true WHERE turma_id='${turma}';`)
  esperado=criarComunicado(randomUUID())
  await Promise.all([iniciar(false,false,execucao()),iniciar(false,false,execucao())])
  if(falhaTransporte)throw falhaTransporte
  assert.equal(estado(esperado),'enviada:1:true')
  assert.equal(Number(efeitos()),antesGrupo+1)
  assert.equal(psql(`SELECT destino_grupo_jid FROM public.notificacoes WHERE id='${esperado}'`),grupoAlvo)
  modoResposta='desconexao'
  esperado=criarComunicado(randomUUID())
  await iniciar(false,false,execucao())
  assert.equal(estado(esperado),'resultado_indeterminado:1:true')
  await iniciar(false,false,execucao())
  if(falhaTransporte)throw falhaTransporte
  assert.equal(Number(efeitos()),antesGrupo+2)
  assert.equal(estado(esperado),'resultado_indeterminado:1:true')
  modoResposta='normal'
  esperado=criarComunicado(randomUUID())
  await iniciar(false,false,{...execucao(),FIXTURE_ACEITE_INDISPONIVEL:'SIM'})
  if(falhaTransporte)throw falhaTransporte
  assert.equal(estado(esperado),'resultado_indeterminado:1:true')
  const tentativa=JSON.parse(psql(`SELECT row_to_json(t) FROM magika_private.tentativas_notificacao t WHERE notificacao_id='${esperado}'`))
  assert.equal((await journal.ler(tentativa.id,'retorno_local')).messageId,tentativa.referencia_transporte)
  assert.equal(psql(`SELECT (aceite_transporte_em IS NULL)::text FROM public.notificacoes WHERE id='${esperado}'`),'true')
  await iniciar(false,false,execucao())
  if(falhaTransporte)throw falhaTransporte
  assert.equal(Number(efeitos()),antesGrupo+3)
  assert.equal(estado(esperado),'resultado_indeterminado:1:true')
  console.log('[OK] Comunicado coletivo. Permissões, vínculo, administração do grupo, idempotência, concorrência e quarentena verificados com transporte simulado.')
 } finally {
  if(filho && filho.exitCode===null && filho.signalCode===null) {
   const fim=once(filho,'close')
   filho.kill('SIGKILL')
   await fim
  }
  server.closeAllConnections()
  await new Promise(resolve=>server.close(resolve))
  await rm(pasta,{recursive:true,force:true})
 }
}
