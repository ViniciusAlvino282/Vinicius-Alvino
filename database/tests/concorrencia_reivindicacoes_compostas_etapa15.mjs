import assert from 'node:assert/strict'
import { randomUUID } from 'node:crypto'
import { setTimeout as esperar } from 'node:timers/promises'
import { Client } from 'pg'

export async function verificarConcorrenciaReivindicacoes(connectionString) {
 const url=new URL(connectionString)
 assert.equal(url.hostname,'127.0.0.1')
 assert.match(url.pathname,/^\/magika_adaptador_[a-f0-9]{8}$/)
 assert.equal(url.username,'postgres')
 const conectar=()=>new Client({connectionString,connectionTimeoutMillis:3000,statement_timeout:6000})
 const controle=conectar(), a=conectar(), b=conectar()
 try {
  await Promise.all([controle.connect(),a.connect(),b.connect()])
  const {rows:[{banco,bloqueios}]}=await controle.query(`select current_database() as banco,
    (select count(*)::int from pg_constraint where conname='integracao_bloqueada') as bloqueios`)
  assert.equal('/'+banco,url.pathname)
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

  const iniciar=async client=>{
   await client.query('begin; set local role service_role')
   await client.query("select set_config('request.jwt.claims',$1,true)",[JSON.stringify({sub:usuario})])
  }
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
  let bloqueada=false
  try {
   for(let tentativa=0;tentativa<40&&!bloqueada;tentativa++) {
    bloqueada=(await controle.query('select $1::int=any(pg_blocking_pids($2)) as bloqueada',[pidA,pidB])).rows[0].bloqueada
    if(!bloqueada)await esperar(25)
   }
   assert.ok(bloqueada,'Revogação não aguardou a reivindicação')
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
  console.log('OK lote concorrente: vencedor único, persistência após COMMIT e revogação serializada')
 } finally {await Promise.allSettled([a.end(),b.end(),controle.end()])}
}
