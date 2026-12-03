import { createHash, verify } from 'node:crypto'
import { avaliarDrenagem } from './avaliar-drenagem-suplementar.mjs'
const gates=['preflight','candidato','seguranca','crm','consumidores','whatsapp','backup','recuperacao','contingencia','janela']
const hex=v=>typeof v==='string'&&/^[0-9a-f]{64}$/.test(v)
const sha=v=>typeof v==='string'&&/^[0-9a-f]{40}$/.test(v)
const digest=v=>createHash('sha256').update(JSON.stringify(v)).digest('hex')
const token=v=>typeof v==='string'&&/^[a-zA-Z0-9_.:-]{1,128}$/.test(v)
function validContext(c){
 return c&&sha(c.backend)&&sha(c.frontend)&&hex(c.candidato)&&hex(c.inventario)&&hex(c.snapshot)&&token(c.destino)&&token(c.janela)
}
// Exact ordered signed fields; trust anchors and required identities must be
// supplied from a separately reviewed configuration, never the evidence bundle.
export function mensagemEvidencia(e){
 return JSON.stringify([e.tipo,e.sujeito,e.estado,e.backend,e.frontend,e.candidato,e.inventario,e.snapshot,e.destino,e.janela,e.emitidaEm,e.expiraEm,e.artefato,e.revisor])
}
function validar(e,tipo,sujeito,c,trust,now){
 if(!e||e.tipo!==tipo||e.sujeito!==sujeito||e.estado!=='APROVADO'||!hex(e.artefato)||!token(e.revisor))return false
 for(const k of ['backend','frontend','candidato','inventario','snapshot','destino','janela'])if(e[k]!==c[k])return false
 const inicio=Date.parse(e.emitidaEm),fim=Date.parse(e.expiraEm)
 if(!Number.isFinite(inicio)||!Number.isFinite(fim)||inicio>now||fim<=now||fim<=inicio||fim-inicio>3600000)return false
 const pub=Object.hasOwn(trust??{},e.revisor)?trust[e.revisor]:null
 if(!pub||typeof e.assinatura!=='string'||!/^[A-Za-z0-9+/]+={0,2}$/.test(e.assinatura))return false
 try{return verify(null,Buffer.from(mensagemEvidencia(e)),pub,Buffer.from(e.assinatura,'base64'))}catch{return false}
}
export function avaliarPortoes({contexto:c,coleta,manifesto,evidencias,politica,now=Date.now()}={}){
 const bloqueios=[]
 if(!validContext(c)||!Number.isSafeInteger(now))return {autorizado:false,resultado:'BLOQUEADO',bloqueios:['contexto_invalido']}
 const lista=Array.isArray(evidencias)?evidencias:[]
 const fontes=politica?.consumidores
 const trust=politica?.revisores
 const ver=(tipo,sujeito)=>{
  const encontrados=lista.filter(e=>e?.tipo===tipo&&e.sujeito===sujeito)
  const permitido=politica?.revisoresPorTipo?.[tipo]
  return encontrados.length===1&&Array.isArray(permitido)&&permitido.includes(encontrados[0].revisor)&&validar(encontrados[0],tipo,sujeito,c,trust,now)
 }
 if(!Array.isArray(fontes)||!fontes.length||!fontes.every(x=>token(x?.id)&&['produtor','consumidor'].includes(x?.tipo))||new Set(fontes.map(x=>x.id)).size!==fontes.length||!fontes.some(x=>x.tipo==='produtor')||!fontes.some(x=>x.tipo==='consumidor')||digest(fontes)!==c.inventario)bloqueios.push('inventario_externo_invalido')
 if(!coleta||digest(coleta)!==c.snapshot||coleta.cronAtivo!==0||coleta.acoesDesconhecidas!==0||!Number.isFinite(Date.parse(coleta.instante))||Date.parse(coleta.instante)>now||now-Date.parse(coleta.instante)>300000)bloqueios.push('coleta_invalida')
 const produtores=Array.isArray(fontes)&&fontes.some(x=>x?.tipo==='produtor')&&fontes.filter(x=>x?.tipo==='produtor').every(x=>ver('suspensao',x.id))
 const consumidores=Array.isArray(fontes)&&fontes.some(x=>x?.tipo==='consumidor')&&fontes.filter(x=>x?.tipo==='consumidor').every(x=>ver('suspensao',x.id))
 const cron=coleta?.cronAtivo===0&&ver('suspensao','cron')
 const drenagem=avaliarDrenagem({...coleta?.evidencia,produtoresSuspensos:produtores,consumidoresSuspensos:consumidores,cronSuspenso:cron})
 bloqueios.push(...drenagem.bloqueios.map(x=>'drenagem:'+x))
 for(const gate of gates)if(!ver('portao',gate))bloqueios.push('portao:'+gate)
 if(!manifesto||manifesto.backend!==c.backend||manifesto.frontend!==c.frontend||manifesto.candidato!==c.candidato||manifesto.autorizado!==false||manifesto.versao!==1)bloqueios.push('manifesto_invalido')
 return {autorizado:false,resultado:bloqueios.length?'BLOQUEADO':'AGUARDANDO_AUTORIZACAO_INDEPENDENTE',bloqueios}
}
export function gerarManifestoSuplementar(c){
 if(!validContext(c))throw Error('Contexto incompleto')
 return {versao:1,backend:c.backend,frontend:c.frontend,candidato:c.candidato,inventario:c.inventario,snapshot:c.snapshot,destino:c.destino,janela:c.janela,portoes:[...gates],autorizado:false}
}
export const hashEvidencia=digest
