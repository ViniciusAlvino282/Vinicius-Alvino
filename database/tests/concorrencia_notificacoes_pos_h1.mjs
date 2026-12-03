import assert from 'node:assert/strict'
import {randomUUID} from 'node:crypto'
import {conectarAoClone,definirPapel,aguardarBloqueio} from './concorrencia_reivindicacoes_compostas_etapa15.mjs'

export async function verificarCorridaNotificacoes(url){
 const conectar=conectarAoClone(url)
 const [controle,renovacao,worker,rival]=Array.from({length:4},conectar)
 try{
  await Promise.all([controle,renovacao,worker,rival].map(c=>c.connect()))
  const {rows:[v]}=await controle.query("select v.worker_id,v.usuario_id from magika_private.vinculos_workers_operacionais v join public.sessoes_bot s on s.id=v.sessao_id join public.bots b on b.id=s.bot_id where v.finalidade='notificacao' and b.habilitado_operacao and v.revogado_em is null")
  const {rows:[base]}=await controle.query("select aluno_id,grupo_id,periodo_acesso_id from public.notificacoes where chave_evento='fixture-legado-1'")
  const [aluno,grupo,periodo]=[base.aluno_id,base.grupo_id,base.periodo_acesso_id]
  const definir=c=>definirPapel(c,'authenticated',v.usuario_id)
  const criar=(id,tipo='acesso_vencido')=>controle.query(
   "insert into public.notificacoes(id,aluno_id,grupo_id,periodo_acesso_id,tipo,canal,chave_evento,mensagem,agendada_para) values ($1,$2,$3,$4,$5,'whatsapp',$1::uuid::text,'Fixture preservada',now()-interval '3 days')",
   [id,aluno,grupo,periodo,tipo])
  const renovar=async()=>{
   await renovacao.query('begin')
   await renovacao.query('select pg_advisory_xact_lock(hashtextextended($1,0))',[aluno+':'+grupo])
   const id=randomUUID()
   await renovacao.query("insert into public.periodos_acesso(id,aluno_id,grupo_id,inicio_em,termina_em,status) values ($1,$2,$3,now(),now()+interval '10 days','ativo')",[id,aluno,grupo])
   return id
  }
  const removerPeriodo=id=>controle.query('delete from public.periodos_acesso where id=$1',[id])
  const reivindicar=c=>c.query('select notificacao_id,lease_token from public.reivindicar_notificacoes(100,$1,240)',[v.worker_id])
  const iniciar=(c,id,lease)=>c.query('select public.iniciar_envio_notificacao($1,$2,$3) as iniciou',[id,v.worker_id,lease])
  const estado=async id=>(await controle.query('select * from public.notificacoes where id=$1',[id])).rows[0]
  const verificarCancelada=async(id,fase,tentativas)=>{
   const n=await estado(id)
   assert.equal(n.status,'cancelada')
   assert.equal(n.mensagem,'Fixture preservada')
   assert.equal(n.tentativas,tentativas)
   assert.equal(n.envio_iniciado_em,null)
   assert.equal(n.enviada_em,null)
   assert.equal(n.lease_token,null)
   const auditoria=n.dados.obsolescencia_pos_h1
   assert.equal(auditoria.fase,fase)
   assert.equal(auditoria.motivo,'acesso_protegido')
   assert.equal(auditoria.status_anterior,fase==='inicio'?'processando':'pendente')
   assert.ok(Number.isFinite(Date.parse(auditoria.em)))
  }

  const antes=randomUUID(), manual=randomUUID()
  await criar(antes)
  await criar(manual,'mensagem_manual')
  const primeira=await renovar()
  await renovacao.query('commit')
  await definir(worker)
  const lote=await reivindicar(worker)
  assert.ok(lote.rows.some(n=>n.notificacao_id===manual))
  assert.ok(!lote.rows.some(n=>n.notificacao_id===antes))
  await worker.query('commit')
  await verificarCancelada(antes,'reivindicacao',0)
  await removerPeriodo(primeira)

  const durante=randomUUID()
  await criar(durante)
  const segunda=await renovar()
  await definir(worker)
  const {lease_token:lease}=(await reivindicar(worker)).rows.find(n=>n.notificacao_id===durante)
  await definir(rival)
  assert.ok(!(await reivindicar(rival)).rows.some(n=>n.notificacao_id===durante))
  await rival.query('rollback')
  await worker.query('commit')
  assert.equal((await estado(durante)).lease_token,lease)
  await definir(worker)
  assert.equal((await iniciar(worker,durante,randomUUID())).rows[0].iniciou,false)
  const pendente=iniciar(worker,durante,lease)
  pendente.catch(()=>{})
  await aguardarBloqueio(controle,renovacao.processID,worker.processID)
  await renovacao.query('commit')
  assert.equal((await pendente).rows[0].iniciou,false)
  assert.equal((await iniciar(worker,durante,lease)).rows[0].iniciou,false)
  await worker.query('commit')
  await verificarCancelada(durante,'inicio',1)
  await removerPeriodo(segunda)

  const depois=randomUUID()
  await criar(depois)
  await definir(worker)
  const ultimo=(await reivindicar(worker)).rows.find(n=>n.notificacao_id===depois)
  assert.equal((await iniciar(worker,depois,ultimo.lease_token)).rows[0].iniciou,true)
  const renovacaoPendente=renovar()
  renovacaoPendente.catch(()=>{})
  await aguardarBloqueio(controle,worker.processID,renovacao.processID)
  await worker.query('commit')
  await renovacaoPendente
  await renovacao.query('commit')
  await controle.query("update public.notificacoes set lease_expires_at=now()-interval '1 second' where id=$1",[depois])
  await definir(worker)
  assert.ok(!(await reivindicar(worker)).rows.some(n=>n.notificacao_id===depois))
  await worker.query('commit')
  const recuperada=await estado(depois)
  assert.equal(recuperada.status,'resultado_indeterminado')
  assert.ok(recuperada.envio_iniciado_em)
  assert.equal(recuperada.enviada_em,null)
  assert.equal(recuperada.tentativas,1)
 } finally {
  await Promise.allSettled([controle,renovacao,worker,rival].map(c=>c.end()))
 }
}
