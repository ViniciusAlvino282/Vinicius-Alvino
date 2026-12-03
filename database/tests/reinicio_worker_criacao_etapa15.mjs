import assert from 'node:assert/strict'
import { spawn } from 'node:child_process'
import { randomBytes,randomUUID } from 'node:crypto'
import { once } from 'node:events'
import { mkdir,mkdtemp,readFile,rm,writeFile } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { fileURLToPath } from 'node:url'

const modulo='data:text/javascript,'+encodeURIComponent(`
 import {appendFileSync,readFileSync} from 'node:fs'
 const conta='5581999900850@s.whatsapp.net'
 export function createWhatsApp(){
  return {start(){},async stop(){},async waitOpen(){},isOpen(){return true},socket(){
   return {
    user:{id:conta},
    async onWhatsApp(numero){
     if(process.env.FIXTURE_ETAPA==='temporaria')throw new Error('Consulta temporaria')
     return [{exists:true,jid:numero+'@s.whatsapp.net'}]
    },
    async groupCreate(subject,lista){
     const id=process.env.FIXTURE_GRUPO_JID
     appendFileSync(process.env.FIXTURE_EFEITOS,JSON.stringify({
      id,subject,addressingMode:'pn',participants:[{id:conta,admin:'admin'},...lista.map(id=>({id}))]
     })+'\\n')
     if(process.env.FIXTURE_ETAPA==='interromper')process.kill(process.pid,'SIGKILL')
     return {id,subject}
    },
    async groupMetadata(id){
     if(process.env.FIXTURE_ETAPA==='temporaria')throw new Error('Consulta temporaria')
     return readFileSync(process.env.FIXTURE_EFEITOS,'utf8').trim().split('\\n').map(JSON.parse).filter(r=>r.id===id).at(-1)
    },
    async groupParticipantsUpdate(id,lista,acao){
     const anterior=await this.groupMetadata(id)
     const participants=acao==='add'?[...anterior.participants,...lista.map(id=>({id}))]:
      anterior.participants.filter(p=>!lista.includes(p.id))
     appendFileSync(process.env.FIXTURE_EFEITOS,JSON.stringify({...anterior,participants,size:participants.length,acao})+'\\n')
     return lista.map(jid=>({jid,status:'200'}))
    }
   }
  }}
 }
`)
const isolador='data:text/javascript,'+encodeURIComponent(`
 import {registerHooks} from 'node:module'
 const fetchOriginal=globalThis.fetch
 globalThis.fetch=(entrada,opcoes)=>{
  if(process.env.FIXTURE_ETAPA==='perder-registro' &&
    typeof opcoes?.body==='string' && opcoes.body.includes('"p_rpc":"registrar_grupo_criado_whatsapp"')){
   process.kill(process.pid,'SIGKILL')
   return new Promise(()=>{})
  }
  return fetchOriginal(entrada,opcoes)
 }
 registerHooks({resolve(id,ctx,next){
  if(id==='./whatsapp.js')return {url:${JSON.stringify(modulo)},shortCircuit:true}
  if(id==='@whiskeysockets/baileys')throw new Error('Transporte real bloqueado')
  return next(id,ctx)
 }})
`)

export async function homologarReinicioCriacao({ambiente,psql,fixture}) {
 assert.equal(new URL(ambiente.SUPABASE_URL).hostname,'127.0.0.1')
 const pasta=await mkdtemp(join(tmpdir(),'magika-criacao-h1-'))
 const sessao=join(pasta,'wa'),journal=join(pasta,'journal'),efeitos=join(pasta,'efeitos.ndjson')
 const chave=randomBytes(32).toString('hex')
 const criarTurma=(telefone,segundoTelefone)=>{
  const [curso,turma,aluno,produto,matricula]=Array.from({length:5},()=>randomUUID())
  psql(`INSERT INTO public.cursos(id,nome,formato) VALUES('${curso}','Curso H1','turma');
    INSERT INTO public.turmas(id,curso_id,nome,status,inicio_em,data_inicio)
      VALUES('${turma}','${curso}','Turma H1','ativa',now()-interval '1 day',current_date-1);
    INSERT INTO public.alunos(id,nome,telefone) VALUES('${aluno}','Aluno H1','${telefone}');
    INSERT INTO public.produtos(id,curso_id,turma_id,nome,tipo,duracao_dias)
      VALUES('${produto}','${curso}','${turma}','Matricula H1','matricula_turma',30);
    INSERT INTO public.matriculas(id,aluno_id,curso_id,turma_id,produto_id,status)
      VALUES('${matricula}','${aluno}','${curso}','${turma}','${produto}','solicitada');
    INSERT INTO public.pagamentos(aluno_id,matricula_id,produto_id,valor,status)
      VALUES('${aluno}','${matricula}','${produto}',1,'aprovado');`)
  if(segundoTelefone)psql(`WITH a AS (
    INSERT INTO public.alunos(nome,telefone) VALUES('Aluno H1 dois','${segundoTelefone}') RETURNING id
   ), m AS (
    INSERT INTO public.matriculas(aluno_id,curso_id,turma_id,produto_id,status)
      SELECT id,'${curso}','${turma}','${produto}','solicitada' FROM a RETURNING id,aluno_id
   )
   INSERT INTO public.pagamentos(aluno_id,matricula_id,produto_id,valor,status)
      SELECT aluno_id,id,'${produto}',1,'aprovado' FROM m;`)
  return turma
 }
 const executar=async(turma,etapa,grupo,operacao,maxParticipantes=1)=>{
  const env={SystemRoot:process.env.SystemRoot,...ambiente,WORKER_CRIACAO_MODE:'PRODUCAO',
   WORKER_CRIACAO_TURMA_ID:turma,WORKER_CRIACAO_MAX_PARTICIPANTES:String(maxParticipantes),WORKER_CRIACAO_CONFIRMA_WHATSAPP:'SIM',WORKER_CONFIRMA_PRODUCAO:'SIM',
   WA_DEDICADO_CONFIRMADO:'SIM',WA_RECUPERACAO_CONFIRMA:'SIM',WA_CONTA_AUTORIZADA:'5581999900850@s.whatsapp.net',WA_AUTH_DIR:sessao,WA_CRIACAO_JOURNAL_DIR:journal,WA_CRIACAO_JOURNAL_HMAC:chave,
   FIXTURE_ETAPA:etapa,FIXTURE_GRUPO_JID:grupo,FIXTURE_EFEITOS:efeitos}
  const processo=spawn(process.execPath,['--import',isolador,
   fileURLToPath(new URL(operacao?'../../src/recuperarCriacaoGrupo.js':'../../src/workerCriacaoGrupos.js',import.meta.url)),
   ...(operacao?[operacao]:[])],{env})
  let stderr=''
  processo.stdout.on('data',chunk=>stderr+=chunk)
  processo.stderr.on('data',chunk=>stderr+=chunk)
  const timeout=setTimeout(()=>processo.kill('SIGKILL'),10000)
  try {
   const [codigo,sinal]=await once(processo,'close')
   return {codigo,sinal,stderr}
  } finally {clearTimeout(timeout)}
 }
 const estado=turma=>psql(`SELECT status||':'||tentativas_externas FROM public.operacoes_criacao_grupo_whatsapp
   WHERE turma_id='${turma}' ORDER BY created_at DESC,id DESC LIMIT 1;`)
 const efeitosExternos=async()=>(await readFile(efeitos,'utf8')).trim().split('\n').map(JSON.parse)
 try {
  await Promise.all([mkdir(sessao),mkdir(journal)])
  if(fixture){
   assert.match(fixture.turma,/^[0-9a-f-]{36}$/)
   const completo=await executar(fixture.turma,'confirmar',fixture.jid)
   assert.equal(completo.codigo,0,completo.stderr)
   assert.equal(estado(fixture.turma),'concluida:1')
   assert.equal((await executar(fixture.turma,'reutilizar',fixture.jid)).codigo,0)
   assert.deepEqual((await efeitosExternos()).map(x=>x.id),[fixture.jid])
   console.log('OK ADM: criação simulada de grupo a partir da compra aprovada pelo CRM')
   return
  }
  const turma=criarTurma('+5581999900851')
  const grupo='120363000000008511@g.us'
  assert.equal((await executar(turma,'temporaria',grupo)).codigo,1)
  assert.equal(estado(turma),'falha:0')
  psql(`UPDATE public.operacoes_criacao_grupo_whatsapp SET updated_at=now()-interval '2 minutes' WHERE turma_id='${turma}';`)
  const interrompido=await executar(turma,'interromper',grupo)
  assert.notEqual(interrompido.codigo,0,interrompido.stderr)
  assert.equal(estado(turma),'processando:1',interrompido.stderr)
  assert.deepEqual((await efeitosExternos()).map(x=>x.id),[grupo])
  psql(`UPDATE public.operacoes_criacao_grupo_whatsapp SET lease_expires_at=now()-interval '1 second' WHERE status='processando' AND turma_id='${turma}';`)
  assert.equal((await executar(turma,'reiniciar',grupo)).codigo,2)
  assert.equal(estado(turma),'indeterminada:1')
  assert.deepEqual((await efeitosExternos()).map(x=>x.id),[grupo])
  const turmaNova=criarTurma('+5581999900852')
  const grupoNovo='120363000000008512@g.us'
  const completo=await executar(turmaNova,'confirmar',grupoNovo)
  assert.equal(completo.codigo,0,completo.stderr)
  assert.equal(estado(turmaNova),'concluida:1')
  assert.deepEqual((await efeitosExternos()).map(x=>x.id),[grupo,grupoNovo])
  assert.equal((await executar(turmaNova,'reutilizar',grupoNovo)).codigo,0)
  assert.equal((await efeitosExternos()).length,2)
  const turmaMultipla=criarTurma('+5581999900856','+5581999900857')
  const grupoMultiplo='120363000000008516@g.us'
  const multipla=await executar(turmaMultipla,'confirmar',grupoMultiplo,null,2)
  assert.equal(multipla.codigo,0,multipla.stderr)
  assert.equal(estado(turmaMultipla),'concluida:1',multipla.stderr)
  assert.equal((await efeitosExternos()).at(-1).participants.length,3)
  const turmaRecuperar=criarTurma('+5581999900855','+5581999900858')
  const grupoRecuperar='120363000000008515@g.us'
  const perda=await executar(turmaRecuperar,'perder-registro',grupoRecuperar,null,2)
  assert.notEqual(perda.codigo,0,perda.stderr)
  assert.equal(estado(turmaRecuperar),'processando:1',perda.stderr)
  assert.equal((await efeitosExternos()).length,4)
  const operacaoRecuperar=psql(`SELECT id FROM public.operacoes_criacao_grupo_whatsapp WHERE turma_id='${turmaRecuperar}';`)
  assert.match(operacaoRecuperar,/^[0-9a-f-]{36}$/)
  psql(`UPDATE public.operacoes_criacao_grupo_whatsapp SET lease_expires_at=now()-interval '1 second' WHERE id='${operacaoRecuperar}';`)
  assert.equal((await executar(turmaRecuperar,'reiniciar',grupoRecuperar,null,2)).codigo,2)
  psql(`UPDATE magika_private.vinculos_workers_operacionais SET revogado_em=now() WHERE worker_id='${ambiente.WORKER_OPERACIONAL_ID}';`)
  const recuperada=await executar(turmaRecuperar,'recuperar',grupoRecuperar,operacaoRecuperar)
  assert.equal(recuperada.codigo,0,recuperada.stderr)
  assert.equal(estado(turmaRecuperar),'concluida:1',recuperada.stderr)
  assert.equal((await efeitosExternos()).length,4)
  console.log('OK ferramenta de recuperacao: comprovou o grupo pelo journal apos revogacao sem mutacao externa')
  console.log('OK processo operacional de criacao: falha antes do marcador, interrupcao, reinicio e confirmacao sem duplicidade')
 } finally {await rm(pasta,{recursive:true,force:true})}
}

export async function homologarParticipacaoOperacional({ambiente,psql,finalidade,fixture}) {
 assert.equal(new URL(ambiente.SUPABASE_URL).hostname,'127.0.0.1')
 assert.ok(['inclusao','remocao'].includes(finalidade))
 const inclusao=finalidade==='inclusao'
 const pasta=await mkdtemp(join(tmpdir(),'magika-participacao-h1-'))
 const efeitos=join(pasta,'efeitos.ndjson')
 const [curso,turma,grupo,aluno,produto,matricula,pagamento,operacao]=Array.from({length:8},()=>randomUUID())
 const jid=fixture?.jid??(inclusao?'120363000000008513@g.us':'120363000000008514@g.us')
 const telefone=fixture?.telefone??(inclusao?'5581999900853':'5581999900854')
 const alvo=telefone+'@s.whatsapp.net'
 const participantes=[{id:'5581999900850@s.whatsapp.net',admin:'admin'},...(!inclusao||fixture?.jaPresente?[{id:alvo}]:[])]
 try {
  await writeFile(efeitos,JSON.stringify({id:jid,subject:'Fixture H1',addressingMode:'pn',size:participantes.length,participants:participantes})+'\n')
  if(!fixture)psql(`INSERT INTO public.cursos(id,nome,formato) VALUES('${curso}','Curso H1','turma');
    INSERT INTO public.turmas(id,curso_id,nome,status,inicio_em,data_inicio)
      VALUES('${turma}','${curso}','Turma H1','ativa',now()-interval '1 day',current_date-1);
    INSERT INTO public.grupos_whatsapp(id,nome,whatsapp_group_id,ativo,autorizado,disponivel_no_whatsapp,modo_operacao)
      VALUES('${grupo}','Fixture H1','${jid}',true,true,true,'operacao_controlada');
    INSERT INTO public.turmas_grupos_whatsapp(turma_id,grupo_whatsapp_id,ativo) VALUES('${turma}','${grupo}',true);
    INSERT INTO public.alunos(id,nome,telefone) VALUES('${aluno}','Aluno H1','+${telefone}');
    INSERT INTO public.produtos(id,curso_id,turma_id,nome,tipo,duracao_dias)
      VALUES('${produto}','${curso}','${turma}','Matricula H1','matricula_turma',30);
    ${inclusao?`INSERT INTO public.matriculas(id,aluno_id,curso_id,turma_id,produto_id,status)
      VALUES('${matricula}','${aluno}','${curso}','${turma}','${produto}','solicitada');
      INSERT INTO public.pagamentos(id,aluno_id,matricula_id,produto_id,valor,status)
      VALUES('${pagamento}','${aluno}','${matricula}','${produto}',1,'aprovado');`:
      `INSERT INTO public.participacoes_grupo(aluno_id,grupo_id,status) VALUES('${aluno}','${grupo}','remocao_pendente');
      INSERT INTO public.operacoes_grupo_whatsapp(id,aluno_id,grupo_id,acao,status)
        VALUES('${operacao}','${aluno}','${grupo}','remover','pendente');`}`)
  const idOperacao=fixture?.idOperacao??
   (inclusao?psql(`SELECT id FROM public.operacoes_grupo_whatsapp WHERE pagamento_id='${pagamento}' AND acao='adicionar';`):operacao)
  assert.match(idOperacao,/^[0-9a-f-]{36}$/)
  const executar=async etapa=>{
   const prefixo=inclusao?'WORKER_INCLUSAO':'WORKER_GRUPOS'
   const env={SystemRoot:process.env.SystemRoot,...ambiente,[prefixo+'_MODE']:'PRODUCAO',
    [prefixo+'_OPERACAO_ID']:idOperacao,[prefixo+'_CONFIRMA_'+(inclusao?'ADICAO':'REMOCAO')]:'SIM',
    WORKER_CONFIRMA_PRODUCAO:'SIM',WA_DEDICADO_CONFIRMADO:'SIM',WA_AUTH_DIR:pasta,
    FIXTURE_ETAPA:etapa,FIXTURE_EFEITOS:efeitos}
   const arquivo=inclusao?'workerInclusaoGrupos.js':'workerGrupos.js'
   const subprocesso=spawn(process.execPath,['--import',isolador,fileURLToPath(new URL('../../src/'+arquivo,import.meta.url))],{env})
   let log=''
   for(const canal of [subprocesso.stdout,subprocesso.stderr])canal.on('data',p=>{log+=p})
   const timeout=setTimeout(()=>subprocesso.kill('SIGKILL'),10000)
   try {const [codigo]=await once(subprocesso,'close');return {codigo,log}}
   finally {clearTimeout(timeout)}
  }
  const estado=()=>psql(`SELECT status FROM public.operacoes_grupo_whatsapp WHERE id='${idOperacao}';`)
  const eventos=async()=>(await readFile(efeitos,'utf8')).trim().split('\n').map(JSON.parse)
  if(fixture?.jaPresente){
   const execucao=await executar('confirmar')
   assert.equal(estado(),'concluida',execucao.log)
   assert.equal(execucao.codigo,0,execucao.log)
   assert.equal((await eventos()).length,1,'Renovação repetiu inclusão de um membro presente')
   return
  }
  const temporaria=await executar('temporaria')
  assert.equal(estado(),'falha',temporaria.log)
  assert.equal((await eventos()).length,1)
  psql(`UPDATE public.operacoes_grupo_whatsapp SET agendada_para=now()-interval '1 second' WHERE id='${idOperacao}';`)
  const execucao=await executar('confirmar')
  assert.equal(estado(),'concluida',execucao.log)
  assert.equal(execucao.codigo,0,execucao.log)
  assert.equal((await eventos()).at(-1).acao,inclusao?'add':'remove')
  await executar('reutilizar')
  assert.equal(estado(),'concluida')
  assert.equal((await eventos()).length,2)
  console.log('OK processo operacional de '+finalidade+': falha temporaria, nova instancia e efeito confirmado sem duplicidade')
 } finally { await rm(pasta,{recursive:true,force:true}) }
}
