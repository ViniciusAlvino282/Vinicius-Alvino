import { spawn } from 'node:child_process'
import { createClient } from '@supabase/supabase-js'
import assert from 'node:assert/strict'
import { setTimeout as sleep } from 'node:timers/promises'
assert.equal(process.env.WORKER_INTEGRACAO_CONFIRMA_TURMA_TESTE,'SIM')
const db=createClient(process.env.SUPABASE_URL,process.env.SUPABASE_SECRET_KEY,{auth:{persistSession:false,autoRefreshToken:false}})
const fixtures=[
 {suffix:'001',op:'6ed0a05a-1b3e-4c98-a4bc-2702f4000013',aluno:'6ed0a05a-1b3e-4c98-a4bc-2702f4000011',grupo:'6ed0a05a-1b3e-4c98-a4bc-2702f4000012',phone:'81999990082',crash:'ANTES_MARCADOR'},
 {suffix:'002',op:'6ed0a05a-1b3e-4c98-a4bc-2702f4000023',aluno:'6ed0a05a-1b3e-4c98-a4bc-2702f4000021',grupo:'6ed0a05a-1b3e-4c98-a4bc-2702f4000022',phone:'81999990083',crash:'APOS_MARCADOR'}
]
async function op(id){const {data,error}=await db.from('operacoes_grupo_whatsapp').select('status,tentativas,chamada_externa_iniciada_em,lease_expires_at').eq('id',id).single();if(error)throw error;return data}
async function part(f){const {data,error}=await db.from('participacoes_grupo').select('status').eq('aluno_id',f.aluno).eq('grupo_id',f.grupo).single();if(error)throw error;return data}
function worker(f,crash){
 return new Promise((resolve,reject)=>{
  const child=spawn(process.execPath,['src/workerGrupos.js'],{env:{...process.env,WORKER_GRUPOS_MODE:'INTEGRACAO',WORKER_GRUPOS_OPERACAO_ID:f.op,WORKER_GRUPOS_LIMIT:'1',WORKER_INTEGRACAO_PARTICIPANTES_INICIAIS:f.phone,WORKER_INTEGRACAO_TEST_CRASH:crash},stdio:['ignore','pipe','pipe']})
  let logs=''
  for(const stream of [child.stdout,child.stderr])stream.on('data',d=>{logs+=d.toString()})
  child.on('error',reject)
  child.on('close',(code,signal)=>resolve({code,signal,logs}))
 })
}
for(const f of fixtures)assert.equal((await op(f.op)).status,'pendente')
const killed=await Promise.all(fixtures.map(f=>worker(f,f.crash)))
for(let i=0;i<fixtures.length;i++){
 const f=fixtures[i],p=await op(f.op)
 console.log('Crash',f.crash,killed[i].signal,killed[i].code,p.status)
 assert.equal(killed[i].signal,'SIGKILL')
 assert.equal(p.status,'processando')
 assert.equal(Boolean(p.chamada_externa_iniciada_em),f.crash==='APOS_MARCADOR')
}
await sleep(33000)
const restarted=await Promise.all(fixtures.map(f=>worker(f,'REINICIO')))
for(let i=0;i<fixtures.length;i++)console.log('Restart',fixtures[i].crash,restarted[i].code,restarted[i].logs.slice(-900))
for(const f of fixtures){
 const p=await op(f.op),participacao=await part(f)
 if(f.crash==='ANTES_MARCADOR'){
  assert.equal(p.status,'concluida')
  assert.equal(p.tentativas,2)
  assert.equal(participacao.status,'removido')
 }else{
  assert.equal(p.status,'indeterminada')
  assert.equal(p.tentativas,1)
  assert.equal(participacao.status,'remocao_pendente')
 }
}
console.log('APROVADO: crash real e restart; recuperacao antes da mutacao; bloqueio indeterminado apos marcador.')
