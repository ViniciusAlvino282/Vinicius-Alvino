import {createHash,createPublicKey,verify} from 'node:crypto'
import {avaliarPortoes,hashEvidencia} from './avaliar-portoes-suplementares.mjs'

// Versioned supplementary gate; old evaluator remains for regression only.
// Inputs policy, window registry and checkpoint must be obtained independently
// from trusted custody. This module does not establish that trust or authorize DDL.
const hex=v=>typeof v==='string'&&/^[a-f0-9]{64}$/.test(v)
const token=v=>typeof v==='string'&&/^[A-Za-z0-9_.:-]{1,128}$/.test(v)
const shaBytes=b=>createHash('sha256').update(b).digest('hex')
const digest=hashEvidencia
const maxBytes=16*1024*1024
const fields=['versao','janela','destino','snapshot','fila','operacaoRef','decisao','motivoCodigo','artefato','autor','revisor','instante','anterior']
export function mensagemTriagem(r){return JSON.stringify(['magika-triagem-v1',...fields.map(k=>r[k])])}
export function hashRegistroTriagem(r){return digest([mensagemTriagem(r),r.assinaturaAutor,r.assinaturaRevisor])}
function keyFor(policy,id){
 if(!token(id)||!Object.hasOwn(policy?.revisores??{},id))throw Error('revisor')
 const raw=policy.revisores[id]
 const key=raw?.type==='public'?raw:createPublicKey(raw)
 if(key.asymmetricKeyType!=='ed25519')throw Error('algoritmo')
 return key
}
function fingerprint(policy,id){return shaBytes(keyFor(policy,id).export({type:'spki',format:'der'}))}
function signature(policy,id,msg,sig){
 try{return typeof sig==='string'&&/^[A-Za-z0-9+/]+={0,2}$/.test(sig)&&verify(null,Buffer.from(msg),keyFor(policy,id),Buffer.from(sig,'base64'))}catch{return false}
}
// Accept only actual bytes supplied by a trusted, size-limited reader.
// No paths, URLs or network access from untrusted evidence.
function artifactOk(artifacts,h){
 if(!hex(h)||!(artifacts instanceof Map))return false
 const b=artifacts.get(h)
 return Buffer.isBuffer(b)&&b.length>0&&b.length<=maxBytes&&shaBytes(b)===h
}
function allowed(policy,role,id){return Array.isArray(policy?.[role])&&policy[role].includes(id)}
function independent(policy,a,b){
 try{
  const pa=policy?.pessoas?.[a],pb=policy?.pessoas?.[b]
  return token(pa)&&token(pb)&&pa!==pb&&fingerprint(policy,a)!==fingerprint(policy,b)
 }catch{return false}
}
export function validarTriagem({registros,contexto,politica,artefatos,checkpoint,now}){
 const erros=[]
 if(!Array.isArray(registros)||!checkpoint||!Number.isSafeInteger(checkpoint.quantidade)||checkpoint.quantidade<0||!hex(checkpoint.cabeca)||!Number.isSafeInteger(now))return {ok:false,erros:['checkpoint_invalido']}
 let anterior='0'.repeat(64),ultimo=0
 const vistos=new Set()
 for(const r of registros){
  const t=Date.parse(r?.instante)
  if(!r||r.versao!==1||r.janela!==contexto.janela||r.destino!==contexto.destino||r.snapshot!==contexto.snapshot||r.anterior!==anterior||!['criacao','inclusao','remocao','notificacao'].includes(r.fila)||!hex(r.operacaoRef)||vistos.has(r.operacaoRef)||!['QUARENTENA','RECONCILIACAO_COMPROVADA','OBSOLESCENCIA_COMPROVADA'].includes(r.decisao)||!token(r.motivoCodigo)||!Number.isFinite(t)||t<ultimo||t>now||!artifactOk(artefatos,r.artefato)||!allowed(politica,'autoresTriagem',r.autor)||!allowed(politica,'revisoresTriagem',r.revisor)||!independent(politica,r.autor,r.revisor)||!signature(politica,r.autor,mensagemTriagem(r),r.assinaturaAutor)||!signature(politica,r.revisor,mensagemTriagem(r),r.assinaturaRevisor)){
   erros.push('registro_triagem_invalido');break
  }
  vistos.add(r.operacaoRef);ultimo=t;anterior=hashRegistroTriagem(r)
 }
 if(checkpoint.quantidade!==registros.length||checkpoint.cabeca!==anterior)erros.push('checkpoint_divergente')
 return {ok:erros.length===0,erros}
}
export function avaliarPacoteSuplementar(args={}){
 try{
  const {contexto:c,coleta,politica:p,evidencias,artefatos,registroJanelas,triagem,checkpointTriagem,now=Date.now()}=args
  const base=avaliarPortoes({...args,now})
  const bloqueios=[...base.bloqueios]
  if(!c||!p||!Number.isSafeInteger(now))return {autorizado:false,resultado:'BLOQUEADO',bloqueios:['contexto_invalido']}
  const w=Object.hasOwn(registroJanelas??{},c.janela)?registroJanelas[c.janela]:null
  const inicio=Date.parse(w?.inicio),fim=Date.parse(w?.fim),snap=Date.parse(coleta?.instante)
  if(!w||w.estado!=='ABERTA'||w.destino!==c.destino||w.backend!==c.backend||w.frontend!==c.frontend||w.candidato!==c.candidato||!Number.isFinite(inicio)||!Number.isFinite(fim)||inicio>now||fim<=now||!Number.isFinite(snap)||snap<inicio||snap>=fim)bloqueios.push('janela_nao_vigente')
  const fingerprints=new Set(),pessoas=new Set()
  for(const id of Object.keys(p.revisores??{})){
   const fp=fingerprint(p,id),pessoa=p.pessoas?.[id]
   if(fingerprints.has(fp)||!token(pessoa)||pessoas.has(pessoa))bloqueios.push('identidades_nao_unicas')
   fingerprints.add(fp);pessoas.add(pessoa)
  }
  const lista=Array.isArray(evidencias)?evidencias:[]
  for(const e of lista){
   const t=Date.parse(e.emitidaEm),exp=Date.parse(e.expiraEm)
   if(!artifactOk(artefatos,e.artefato))bloqueios.push('artefato_invalido')
   if(!Number.isFinite(t)||t<inicio||t<snap||!Number.isFinite(exp)||exp>fim)bloqueios.push('evidencia_fora_janela')
   const executor=p.executores?.[e.tipo+':'+e.sujeito]
   if(!independent(p,executor,e.revisor))bloqueios.push('segregacao_revisor')
  }
  if(Array.isArray(triagem)&&triagem.some(r=>Date.parse(r?.instante)<snap||Date.parse(r?.instante)<inicio||Date.parse(r?.instante)>=fim))bloqueios.push('triagem_fora_janela')
  const t=validarTriagem({registros:triagem,contexto:c,politica:p,artefatos,checkpoint:checkpointTriagem,now})
  bloqueios.push(...t.erros)
  // Triagem is evidence, never a mechanism to zero collector counts.
  return {autorizado:false,resultado:bloqueios.length?'BLOQUEADO':'AGUARDANDO_AUTORIZACAO_INDEPENDENTE',bloqueios:[...new Set(bloqueios)]}
 }catch{return {autorizado:false,resultado:'BLOQUEADO',bloqueios:['pacote_invalido']}}
}
