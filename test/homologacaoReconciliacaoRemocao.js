import assert from 'node:assert/strict'
import { spawnSync } from 'node:child_process'
import { createClient } from '@supabase/supabase-js'
assert.equal(process.env.WORKER_INTEGRACAO_CONFIRMA_TURMA_TESTE,'SIM')
const opId='6ed0a05a-1b3e-4c98-a4bc-2702f4000023'
const db=createClient(process.env.SUPABASE_URL,process.env.SUPABASE_SECRET_KEY,{auth:{persistSession:false,autoRefreshToken:false}})
async function operation(){
 const {data,error}=await db.from('operacoes_grupo_whatsapp').select('status,tentativas').eq('id',opId).single()
 if(error)throw error
 return data
}
async function rpc(params){
 const {data,error}=await db.rpc('reconciliar_remocao_grupo_whatsapp',params)
 return {data,error}
}
const antes=await operation()
assert.equal(antes.status,'indeterminada')
const inconclusiva=await rpc({p_operacao_id:opId,p_membro_encontrado:true,p_resultado_consulta:{consulta_conclusiva:false},p_observacao:'Consulta simulada inconclusiva'})
assert.ok(inconclusiva.error,'Consulta inconclusiva deve ser rejeitada')
assert.equal((await operation()).status,'indeterminada')
const conclusiva=await rpc({p_operacao_id:opId,p_membro_encontrado:true,p_resultado_consulta:{consulta_conclusiva:true,consulta_whatsapp_confirmada:true,membro_encontrado:true},p_observacao:'Simulacao controlada: membro ainda presente'})
if(conclusiva.error)throw conclusiva.error
assert.equal(conclusiva.data,'pendente')
const proc=spawnSync(process.execPath,['src/workerGrupos.js'],{env:{...process.env,WORKER_GRUPOS_MODE:'INTEGRACAO',WORKER_GRUPOS_OPERACAO_ID:opId,WORKER_GRUPOS_LIMIT:'1',WORKER_INTEGRACAO_PARTICIPANTES_INICIAIS:'81999990083'},encoding:'utf8'})
console.log('Worker exit',proc.status)
if(proc.status!==0)console.error((proc.stdout||'')+'\n'+(proc.stderr||''))
assert.equal(proc.status,0)
const final=await operation()
assert.equal(final.status,'concluida')
assert.equal(final.tentativas,antes.tentativas+1)
console.log('APROVADO: reconciliacao inconclusiva bloqueada, conclusiva reabre, worker remove e conclui.')
