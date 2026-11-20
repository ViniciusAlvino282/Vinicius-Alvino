import { spawn } from 'node:child_process'
import { createClient } from '@supabase/supabase-js'
import assert from 'node:assert/strict'
const opId='6ed0a05a-1b3e-4c98-a4bc-2702f4000003'
const alunoId='6ed0a05a-1b3e-4c98-a4bc-2702f4000001'
const grupoId='6ed0a05a-1b3e-4c98-a4bc-2702f4000002'
assert.equal(process.env.WORKER_INTEGRACAO_CONFIRMA_TURMA_TESTE,'SIM')
const db=createClient(process.env.SUPABASE_URL,process.env.SUPABASE_SECRET_KEY,{auth:{persistSession:false,autoRefreshToken:false}})
async function row(table,select,filter){
 const {data,error}=await filter(db.from(table).select(select)).single()
 if(error)throw error
 return data
}
const inicial=await row('operacoes_grupo_whatsapp','id,status,tentativas',q=>q.eq('id',opId))
assert.equal(inicial.status,'pendente','Fixture exclusiva deve estar pendente')
function worker(){
 return new Promise((resolve,reject)=>{
  const child=spawn(process.execPath,['src/workerGrupos.js'],{env:{...process.env,WORKER_GRUPOS_MODE:'INTEGRACAO',WORKER_GRUPOS_OPERACAO_ID:opId,WORKER_GRUPOS_LIMIT:'1',WORKER_INTEGRACAO_PARTICIPANTES_INICIAIS:'81999990081'},stdio:['ignore','pipe','pipe']})
  let output=''
  for(const stream of [child.stdout,child.stderr])stream.on('data',d=>{output+=d.toString()})
  child.on('error',reject)
  child.on('close',code=>resolve({code,output}))
 })
}
const results=await Promise.all([worker(),worker()])
for(const result of results){
 console.log('Worker exit:',result.code)
 console.log(result.output.replace(/81999990081/g,'[telefone-fixture]'))
 assert.equal(result.code,0)
}
const op=await row('operacoes_grupo_whatsapp','status,tentativas,chamada_externa_iniciada_em',q=>q.eq('id',opId))
const participacao=await row('participacoes_grupo','status',q=>q.eq('aluno_id',alunoId).eq('grupo_id',grupoId))
assert.equal(op.status,'concluida')
assert.equal(op.tentativas,inicial.tentativas+1,'Apenas um worker pode reivindicar')
assert.ok(op.chamada_externa_iniciada_em,'Marcador duravel nao persistido')
assert.equal(participacao.status,'removido')
console.log('APROVADO: dois processos independentes, uma reivindicacao, remocao concluida e estado persistido.')
