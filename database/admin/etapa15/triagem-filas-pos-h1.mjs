import assert from 'node:assert/strict'
import {createHash} from 'node:crypto'
import {readFileSync} from 'node:fs'
import {resolve} from 'node:path'
import {pathToFileURL} from 'node:url'

// Proposta de triagem conservadora; somente classifica, nunca altera fila nem autoriza chamada.
export function classificar(x){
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

const campos=['id','fila','status','tentativas','acao','grupoAutorizado','canal','tipo','agendaVencida','periodo','lease','marcador']

export function triarFilas(registros,hashAnterior){
 assert.ok(Array.isArray(registros),'Esperado um inventario JSON de fixtures')
 const ids=new Set()
 for(const registro of registros){
  assert.ok(registro && typeof registro.id==='string' && registro.id.length>0 && !ids.has(registro.id),'Identificador ausente ou duplicado')
  assert.ok(Object.keys(registro).every(campo=>campos.includes(campo)),'Campo fora da projecao de triagem')
  assert.ok(Object.values(registro).every(valor=>valor===null||['string','boolean','number'].includes(typeof valor)),'Valor fora da projecao de triagem')
  ids.add(registro.id)
 }
 const ordenados=[...registros].sort((a,b)=>a.id<b.id?-1:a.id>b.id?1:0)
 const canonicos=ordenados.map(registro=>campos.map(campo=>registro[campo]??null))
 const sha256=createHash('sha256').update(JSON.stringify(canonicos)).digest('hex')
 if(hashAnterior!==undefined)assert.match(hashAnterior,/^[a-f0-9]{64}$/)
 const decisoes=ordenados.map(classificar)
 const totais={}
 for(const {decisao} of decisoes)totais[decisao]=(totais[decisao]??0)+1
 return {status:'BLOQUEADO',sha256,divergencia:hashAnterior===undefined?null:sha256!==hashAnterior,totais,decisoes}
}

if(process.argv[1]&&import.meta.url===pathToFileURL(resolve(process.argv[1])).href){
 assert.ok(process.argv.length===3||process.argv.length===4,'Informe JSON de fixtures e, opcionalmente, hash anterior')
 const resultado=triarFilas(JSON.parse(readFileSync(process.argv[2],'utf8')),process.argv[3])
 console.log(JSON.stringify(resultado,null,2))
 if(resultado.divergencia)process.exitCode=2
}
