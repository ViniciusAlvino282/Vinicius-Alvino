// Ensaio de politica exclusivamente offline: nao representa o comportamento das RPCs.
import test from 'node:test'
import assert from 'node:assert/strict'
import {createHash} from 'node:crypto'

const fixture = Object.freeze([
 ...Array.from({length:5},(_,i)=>({id:'c'+i,fila:'participacao',status:'concluida',tentativas:1,acao:i<2?'adicionar':'remover'})),
 {id:'f0',fila:'participacao',status:'falha',tentativas:1,acao:'adicionar'},
 ...Array.from({length:4},(_,i)=>({id:'i'+i,fila:'participacao',status:'indeterminada',tentativas:2,acao:i<3?'adicionar':'remover',grupoAutorizado:i>=2})),
 ...Array.from({length:8},(_,i)=>({id:'p'+i,fila:'participacao',status:'pendente',tentativas:0,acao:i<5?'adicionar':'remover',grupoAutorizado:i===0})),
 ...Array.from({length:9},(_,i)=>({id:'n'+i,fila:'notificacao',status:'pendente',tentativas:0,canal:i===4?'interno':'whatsapp',tipo:i===0?'acesso_proximo_vencimento':i<4?'acesso_vencido':'remocao_pendente',agendaVencida:true,periodo:i<5?'vencido':'ausente'}))
].map(x=>Object.freeze({...x,lease:null,marcador:null})))
const hash=x=>createHash('sha256').update(JSON.stringify(x)).digest('hex')
// Proposta de triagem conservadora; somente classifica, nunca altera fila nem autoriza chamada.
function classificar(x){
 let decisao='REVISAO_MANUAL'
 if(x.lease || x.marcador) decisao='DRENAR_RECONCILIAR'
 else if(x.fila==='participacao'){
  if(['concluida','falha'].includes(x.status)) decisao='PRESERVAR_SEM_REPROCESSAR'
  else if(x.status==='indeterminada') decisao='QUARENTENA_RECONCILIACAO'
  else if(x.status==='pendente') decisao=x.grupoAutorizado===true?'REVALIDAR_ELEGIBILIDADE':'BLOQUEAR_GRUPO'
 } else if(x.fila==='notificacao' && x.status==='pendente'){
  if(x.canal==='interno') decisao='REAVALIAR_INTERNO'
  else if(x.canal==='whatsapp' && x.tipo==='acesso_proximo_vencimento' && x.periodo==='vencido') decisao='OBSOLETA_PRESERVAR'
  else if(x.canal==='whatsapp') decisao='REAVALIAR_NOTIFICACAO'
 }
 return {id:x.id,decisao,autorizaEnvio:false,autorizaMutacao:false}
}
test('fixture reproduz totais agregados do checkpoint sem dados pessoais',()=>{
 assert.equal(fixture.length,27)
 assert.equal(new Set(fixture.map(x=>x.id)).size,27)
 assert.equal(fixture.filter(x=>x.fila==='participacao').length,18)
 assert.equal(fixture.filter(x=>x.fila==='notificacao').length,9)
})
test('triagem conserva todos os registros e bloqueia todos os efeitos',()=>{
 const antes=hash(fixture), plano=fixture.map(classificar)
 assert.equal(plano.length,27)
 assert.equal(hash(fixture),antes)
 assert.ok(plano.every(x=>!x.autorizaEnvio&&!x.autorizaMutacao))
 const contagem=Object.fromEntries([...new Set(plano.map(x=>x.decisao))].map(d=>[d,plano.filter(x=>x.decisao===d).length]))
 assert.deepEqual(contagem,{PRESERVAR_SEM_REPROCESSAR:6,QUARENTENA_RECONCILIACAO:4,REVALIDAR_ELEGIBILIDADE:1,BLOQUEAR_GRUPO:7,OBSOLETA_PRESERVAR:1,REAVALIAR_NOTIFICACAO:7,REAVALIAR_INTERNO:1})
})
test('classificacao repetida e serializada permanece deterministica',()=>{
 assert.deepEqual(fixture.map(classificar),JSON.parse(JSON.stringify(fixture)).map(classificar))
 assert.deepEqual(fixture.map(classificar),fixture.map(classificar))
})
test('ausencia de autorizacao, marcador, lease e estado desconhecido falham fechados',()=>{
 assert.equal(classificar({...fixture[10],grupoAutorizado:undefined}).decisao,'BLOQUEAR_GRUPO')
 assert.equal(classificar({...fixture[10],lease:'sintetico'}).decisao,'DRENAR_RECONCILIAR')
 assert.equal(classificar({...fixture[10],marcador:'sintetico'}).decisao,'DRENAR_RECONCILIAR')
 assert.equal(classificar({id:'desconhecido',fila:'outra'}).decisao,'REVISAO_MANUAL')
})

test('vence a agenda sem transformar notificação interna em WhatsApp ou comprovar envio',()=>{
 const obsoleta=fixture.find(x=>x.id==='n0')
 const interna=fixture.find(x=>x.id==='n4')
 assert.equal(classificar(obsoleta).decisao,'OBSOLETA_PRESERVAR')
 assert.equal(classificar(interna).decisao,'REAVALIAR_INTERNO')
 assert.equal(classificar({...obsoleta,marcador:'sintetico'}).decisao,'DRENAR_RECONCILIAR')
 assert.ok([obsoleta,interna].every(x=>classificar(x).autorizaEnvio===false))
})
