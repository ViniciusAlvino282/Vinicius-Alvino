import assert from 'node:assert/strict'
import { randomUUID } from 'node:crypto'
import { setTimeout as esperar } from 'node:timers/promises'
import { Client } from 'pg'

export function conectarAoClone(connectionString) {
 const url=new URL(connectionString)
 assert.equal(url.hostname,'127.0.0.1')
 assert.match(url.pathname,/^\/magika_adaptador_[a-f0-9]{8}$/)
 assert.equal(url.username,'postgres')
 return ()=>new Client({connectionString,connectionTimeoutMillis:3000,statement_timeout:6000})
}

export async function definirPapel(client,papel,usuario) {
 await client.query('begin; set local role '+papel)
 await client.query("select set_config('request.jwt.claims',$1,true)",[JSON.stringify({sub:usuario,role:papel})])
}

export async function aguardarBloqueio(controle,bloqueador,bloqueado) {
 for(let tentativa=0;tentativa<40;tentativa++) {
  const {rows:[r]}=await controle.query('select $1::int=any(pg_blocking_pids($2)) as bloqueada',[bloqueador,bloqueado])
  if(r.bloqueada)return
  await esperar(25)
 }
 throw Error('Bloqueio concorrente esperado não foi observado')
}

export async function verificarConcorrenciaReivindicacoes(connectionString) {
 const conectar=conectarAoClone(connectionString)
 const controle=conectar(), a=conectar(), b=conectar()
 try {
  await Promise.all([controle.connect(),a.connect(),b.connect()])
  const {rows:[{banco,bloqueios}]}=await controle.query(`select current_database() as banco,
    (select count(*)::int from pg_constraint where conname='integracao_bloqueada') as bloqueios`)
  assert.equal('/'+banco,new URL(connectionString).pathname)
  assert.equal(bloqueios,0)
  const [usuario,bot,sessao,workerA,workerB,aluno,grupo,operacao]=Array.from({length:8},()=>randomUUID())
  await controle.query('insert into auth.users(id) values($1)',[usuario])
  await controle.query(`insert into public.bots(id,nome,telefone,ativo,habilitado_operacao)
    values($1,'Fixture concorrência','+5581999900941',true,true)`,[bot])
  await controle.query(`insert into public.configuracoes_bot(bot_id,limite_tentativas) values($1,3)
    on conflict(bot_id) do update set limite_tentativas=excluded.limite_tentativas`,[bot])
  await controle.query("insert into public.sessoes_bot(id,bot_id,estado,conectado_em) values($1,$2,'conectado',now())",[sessao,bot])
  await controle.query(`insert into magika_private.vinculos_workers_operacionais(worker_id,sessao_id,usuario_id,finalidade,valido_ate)
    select w,$1,$2,'remocao',now()+interval '1 hour' from unnest($3::uuid[]) w`,[sessao,usuario,[workerA,workerB]])
  await controle.query("insert into public.alunos(id,nome,telefone) values($1,'Fixture concorrência','+5581999900942')",[aluno])
  await controle.query(`insert into public.grupos_whatsapp(id,nome,whatsapp_group_id,ativo,autorizado,disponivel_no_whatsapp,modo_operacao)
    values($1,'Fixture concorrência','120363790900000012@g.us',true,true,true,'operacao_controlada')`,[grupo])
  await controle.query("insert into public.participacoes_grupo(aluno_id,grupo_id,status) values($1,$2,'remocao_pendente')",[aluno,grupo])
  await controle.query(`insert into public.operacoes_grupo_whatsapp(id,aluno_id,grupo_id,acao,status,agendada_para)
    values($1,$2,$3,'remover','pendente',now()-interval '1 hour')`,[operacao,aluno,grupo])

  const iniciar=client=>definirPapel(client,'postgres',usuario)
  const reivindicar=(client,worker)=>client.query('select operacao_id from public.reivindicar_remocoes_grupo_whatsapp($1,1,180)',[worker])
  await Promise.all([iniciar(a),iniciar(b)])
  assert.deepEqual((await reivindicar(a,workerA)).rows,[{operacao_id:operacao}])
  assert.equal((await reivindicar(b,workerB)).rowCount,0)
  assert.deepEqual((await controle.query('select status,tentativas from public.operacoes_grupo_whatsapp where id=$1',[operacao])).rows,
   [{status:'pendente',tentativas:0}])
  await b.query('rollback')

  // A reivindicação retém a autorização até o COMMIT. A revogação aguarda esse ponto.
  const pidA=(await a.query('select pg_backend_pid() as pid')).rows[0].pid
  const pidB=(await b.query('select pg_backend_pid() as pid')).rows[0].pid
  assert.notEqual(pidA,pidB)
  const revogacao=b.query('update magika_private.vinculos_workers_operacionais set revogado_em=clock_timestamp() where worker_id=$1',[workerA])
  revogacao.catch(()=>{})
  try {
   await aguardarBloqueio(controle,pidA,pidB)
   await a.query('commit')
  } catch (erro) {
   await a.query('rollback')
   throw erro
  }
  assert.equal((await revogacao).rowCount,1)
  assert.deepEqual((await controle.query(`select status,tentativas,worker_id,lease_token is not null as possui_lease
    from public.operacoes_grupo_whatsapp where id=$1`,[operacao])).rows,
   [{status:'processando',tentativas:1,worker_id:workerA,possui_lease:true}])
  await iniciar(a)
  await assert.rejects(reivindicar(a,workerA),{code:'42501'})
  await a.query('rollback')
  const {rows:[{lease_token:lease}]}=await controle.query('select lease_token from public.operacoes_grupo_whatsapp where id=$1',[operacao])
  for(const fase of ['autorizar','iniciar']) {
   await iniciar(a)
   await assert.rejects(a.query('select public.transicionar_mutacao_whatsapp($1,$2,$3,$4,$5)',
    [operacao,workerA,lease,fase,'5581999900942@s.whatsapp.net']),{code:'42501'})
   await a.query('rollback')
  }
  const {rows:[marcadores]}=await controle.query(`select mutacao_autorizada_em is null as sem_autorizacao,
    mutacao_inicio_em is null as sem_inicio from public.operacoes_grupo_whatsapp where id=$1`,[operacao])
  assert.deepEqual(marcadores,{sem_autorizacao:true,sem_inicio:true})
  // A mesma ordem de locks precisa valer atraves da entrada autenticada do worker.
  assert.equal((await controle.query(`update public.operacoes_grupo_whatsapp
    set status='pendente',worker_id=null,lease_token=null,lease_expires_at=null where id=$1`,[operacao])).rowCount,1)
  const executar=(client,nome,dados)=>client.query(
   'select public.executar_rpc_worker_operacional($1,$2,$3) as resposta',[nome,dados,workerB])
  await definirPapel(a,'authenticated',usuario)
  const {rows:[{resposta:[dedicada]}]}=await executar(a,'reivindicar_remocao_especifica_grupo_whatsapp',{
   p_operacao_id:operacao,p_lease_segundos:180
  })
  assert.equal(dedicada.operacao_id,operacao)
  const args={p_operacao_id:operacao,p_lease_token:dedicada.lease_token,p_jid:'5581999900942@s.whatsapp.net'}
  const {rows:[{resposta:autorizada}]}=await executar(a,'transicionar_mutacao_whatsapp',{...args,p_fase:'autorizar'})
  assert.equal(autorizada,true)
  await a.query('commit')

  await b.query('begin')
  assert.equal((await b.query('update magika_private.vinculos_workers_operacionais set revogado_em=clock_timestamp() where worker_id=$1',[workerB])).rowCount,1)
  await definirPapel(a,'authenticated',usuario)
  const inicio=assert.rejects(executar(a,'transicionar_mutacao_whatsapp',{...args,p_fase:'iniciar'}),{code:'42501'})
  inicio.catch(()=>{})
  await aguardarBloqueio(controle,pidB,pidA)
  await b.query('commit')
  await inicio
  await a.query('rollback')
  const {rows:[{sem_inicio:semInicio}]}=await controle.query(
   'select mutacao_inicio_em is null as sem_inicio from public.operacoes_grupo_whatsapp where id=$1',[operacao])
  assert.equal(semInicio,true)
  console.log('OK revogacao concorrente na RPC dedicada, entre autorizacao e inicio')
  console.log('OK lote concorrente: vencedor único, persistência após COMMIT e revogação bloqueou autorização e início')
 } finally {await Promise.allSettled([a.end(),b.end(),controle.end()])}
}

export async function verificarRevogacaoEmFase(connectionString,{administrador,titular,execucaoId,parametros,nome,fase}) {
 const conectar=conectarAoClone(connectionString)
 const controle=conectar(), admin=conectar(), worker=conectar()
 try {
  await Promise.all([controle.connect(),admin.connect(),worker.connect()])
  const criacao=nome==='marcar_inicio_criacao_grupo_whatsapp_integracao'
  const estado=async()=>{
   const tabela=criacao?'operacoes_criacao_grupo_whatsapp':'operacoes_grupo_whatsapp'
   const {rows:[r]}=await controle.query(`select md5(to_jsonb(o)::text) as digest from public.${tabela} o
     where id=$1 and execucao_integracao_id=$2`,[parametros.p_operacao_id,execucaoId])
   return r.digest
  }
  const digest=await estado()
  await definirPapel(admin,'magika_integracao',administrador)
  await definirPapel(worker,'magika_integracao',titular)
  const pidAdmin=(await admin.query('select pg_backend_pid() as pid')).rows[0].pid
  const pidWorker=(await worker.query('select pg_backend_pid() as pid')).rows[0].pid
  assert.notEqual(pidAdmin,pidWorker)
  const autorizacao=await admin.query("select public.revogar_executor_integracao($1,$2,'fixture concorrência') as revogada",[execucaoId,titular])
  assert.equal(autorizacao.rows[0].revogada,true)
  const chamada=nome==='reivindicar_inclusao_integracao'
   ? worker.query('select count(*) from public.reivindicar_inclusao_integracao($1,$2,$3)',[execucaoId,parametros.p_worker_id,parametros.p_operacao_id])
   : criacao ? worker.query('select public.marcar_inicio_criacao_grupo_whatsapp_integracao($1,$2,$3,$4)',
     [execucaoId,parametros.p_operacao_id,parametros.p_worker_id,parametros.p_lease_token])
   : worker.query('select public.transicionar_inclusao_integracao($1,$2,$3,$4,$5,$6)',
     [execucaoId,parametros.p_operacao_id,parametros.p_worker_id,parametros.p_lease_token,parametros.p_fase,parametros.p_jid])
  const recusada=assert.rejects(chamada,{code:'42501'})
  recusada.catch(()=>{})
  await aguardarBloqueio(controle,pidAdmin,pidWorker)
  await admin.query('commit')
  await recusada
  await worker.query('rollback')
  assert.equal(await estado(),digest,'Recusa alterou o estado persistido da operação')
  await definirPapel(admin,'magika_integracao',administrador)
  await admin.query("select public.autorizar_executor_integracao($1,$2,clock_timestamp()+interval '15 minutes')",[execucaoId,titular])
  await admin.query('commit')
  console.log('OK revogacao concorrente bloqueou '+fase+' antes de alterar a operacao')
 } finally {await Promise.allSettled([admin.end(),worker.end(),controle.end()])}
}

export async function verificarConcorrenciaInicioCriacao(connectionString,{titular,execucaoId,parametros}) {
 const conectar=conectarAoClone(connectionString)
 const controle=conectar(), primeiro=conectar(), repeticao=conectar()
 try {
  await Promise.all([controle.connect(),primeiro.connect(),repeticao.connect()])
  await Promise.all([definirPapel(primeiro,'magika_integracao',titular),definirPapel(repeticao,'magika_integracao',titular)])
  const pid=async client=>(await client.query('select pg_backend_pid() as pid')).rows[0].pid
  const [pidA,pidB]=await Promise.all([pid(primeiro),pid(repeticao)])
  const iniciar=client=>client.query('select public.marcar_inicio_criacao_grupo_whatsapp_integracao($1,$2,$3,$4) as iniciado',
   [execucaoId,parametros.p_operacao_id,parametros.p_worker_id,parametros.p_lease_token])
  const tentativas=async()=>(await controle.query('select tentativas_externas from public.operacoes_criacao_grupo_whatsapp where id=$1',
   [parametros.p_operacao_id])).rows[0].tentativas_externas
  assert.equal((await iniciar(primeiro)).rows[0].iniciado,true)
  const pendente=iniciar(repeticao)
  pendente.catch(()=>{})
  await aguardarBloqueio(controle,pidA,pidB)
  assert.equal(await tentativas(),0)
  await primeiro.query('commit')
  assert.equal((await pendente).rows[0].iniciado,false)
  await repeticao.query('commit')
  assert.equal(await tentativas(),1)
  console.log('OK inicio de criacao concorrente: um registro, uma tentativa, repeticao recusada apos COMMIT')
  return true
 } finally {await Promise.allSettled([primeiro.end(),repeticao.end(),controle.end()])}
}
