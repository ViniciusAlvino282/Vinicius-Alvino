import assert from 'node:assert/strict'
import { test } from 'node:test'
import { recuperarCriacaoGrupo } from '../src/recuperarCriacaoGrupo.js'

const conta='558191000001@s.whatsapp.net', aluno='558191000002@s.whatsapp.net', jid='12345@g.us'
const op={id:'op',turma_id:'turma',nome_grupo:'Curso',conta_criacao:conta,referencia_criacao:'7K4M9X2P8D6R3N5T',nome_enviado:'Curso [MG-7K4M9X2P8D6R3N5T]',chamada_externa_iniciada_em:'2026-11-26T12:00:00Z',status:'indeterminada'}
const registro={operacaoId:op.id,turmaId:op.turma_id,conta,referencia:op.referencia_criacao,nome:op.nome_enviado,jid}
const detalhe={id:jid,addressingMode:'pn',participants:[{id:aluno},{id:conta,admin:'admin'}]}
function fixture(modo) {
 const estado={consultas:0,mutacoes:0,confirmacoes:0,investigacoes:0,status:'indeterminada'}
 const supabase={
  from(tabela) {
   const q={select:()=>q,eq:()=>q,single:async()=>({data:{...op,status:estado.status}}),order:async()=>({data:[{aluno_id:'aluno',jid_planejado:aluno}]})}
   return q
  },
  async rpc(nome,args) {
   if(nome==='recuperar_jid_criacao_whatsapp') {
    estado.investigacoes++
    if(modo==='falha-persistencia') return {error:true}
    if(!args.p_journal || args.p_journal.jid!==jid || args.p_journal.turmaId!==op.turma_id) return {data:'investigacao_pendente'}
    return {data:'jid_recuperado'}
   }
   assert.equal(nome,'reconciliar_criacao_grupo_whatsapp_multipla')
   estado.confirmacoes++
   assert.equal(args.p_resultado.consulta_conclusiva,true)
   if(modo==='falha-confirmacao') return {error:true}
   estado.status='concluida'
   return {data:'confirmado'}
  }
 }
 const adapter={
  contaCriacao:()=>conta,
  async consultarGrupo() {
   estado.consultas++
   if(modo==='falha-consulta') throw Error('timeout sintetico')
   if(modo==='jid-divergente') return {...detalhe,id:'98765@g.us'}
   if(modo==='ausente') return {...detalhe,participants:[{id:conta,admin:'admin'}]}
   return detalhe
  },
  async investigarCriacaoSemJid(){estado.consultas++;return {motivo:'consulta_inconclusiva',candidatos:[]}},
  identificarAdministrador:()=>modo==='sem-admin'?null:{jid:conta,papel:'admin'},
  criarGrupo(){estado.mutacoes++;assert.fail('mutacao durante reconciliacao')},
  groupCreate(){estado.mutacoes++;assert.fail('mutacao durante reconciliacao')}
 }
 const journal={ler:async()=>modo==='sem-journal'?null:modo==='journal-divergente'?{...registro,turmaId:'outra'}:registro}
 return {estado,contexto:{supabase,adapter,journal,operacaoId:op.id,ambiente:'SIMULACAO',executorId:'executor'}}
}
for(const modo of ['sem-journal','journal-divergente','falha-consulta','jid-divergente','ausente','sem-admin']){
 test('reconciliacao criacao: '+modo+' permanece sem confirmacao e sem mutacao',async()=>{
  const {estado,contexto}=fixture(modo)
  const r=await recuperarCriacaoGrupo(contexto)
  assert.equal(r.reconciliacao,null)
  assert.equal(estado.status,'indeterminada')
  assert.equal(estado.confirmacoes,0)
  assert.equal(estado.mutacoes,0)
  assert.equal(estado.investigacoes,1)
 })
}
test('reconciliacao criacao: falha de persistencia nao autoriza confirmacao',async()=>{
 const {estado,contexto}=fixture('falha-persistencia')
 await assert.rejects(recuperarCriacaoGrupo(contexto),/Falha ao registrar/)
 assert.equal(estado.confirmacoes,0);assert.equal(estado.mutacoes,0)
})
test('reconciliacao criacao: resposta de confirmacao perdida permanece bloqueada',async()=>{
 const {estado,contexto}=fixture('falha-confirmacao')
 assert.equal((await recuperarCriacaoGrupo(contexto)).reconciliacao,'bloqueada_ou_resposta_indisponivel')
 assert.equal(estado.status,'indeterminada');assert.equal(estado.mutacoes,0)
})
test('reconciliacao criacao: nova invocacao apos conclusao nao repete confirmacao',async()=>{
 const {estado,contexto}=fixture('ok')
 assert.equal((await recuperarCriacaoGrupo(contexto)).reconciliacao,'confirmado')
 assert.equal((await recuperarCriacaoGrupo({...contexto,executorId:'executor-reinicio'})).reconciliacao,null)
 assert.equal(estado.confirmacoes,1);assert.equal(estado.mutacoes,0)
})
