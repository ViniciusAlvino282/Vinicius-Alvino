import assert from 'node:assert/strict'
import {createHash,createPublicKey} from 'node:crypto'
import {avaliarPacoteSuplementar} from './avaliar-pacote-suplementar-v2.mjs'
const hex=v=>typeof v==='string'&&/^[a-f0-9]{64}$/.test(v)
const token=v=>typeof v==='string'&&/^[A-Za-z0-9_.:-]{1,128}$/.test(v)
const zero='0'.repeat(64)
// Trusted dedicated connection to separate custody database; no production DDL.
// All changes are supplemental bookkeeping, never authorization to deploy.
export async function abrirJanela(c,id,contexto,inicio,fim){
 assert.ok(token(id)&&contexto?.janela===id)
 await c.query('INSERT INTO evidencia_m08.janelas(id,contexto,inicio,fim) VALUES($1,$2,$3,$4)',[id,contexto,inicio,fim])
}
export async function encerrarJanela(c,id){
 const r=await c.query("UPDATE evidencia_m08.janelas SET estado='ENCERRADA' WHERE id=$1 AND estado='ABERTA'",[id])
 return r.rowCount===1
}
export async function avancarCheckpoint(c,{janela,snapshot,anterior,proximo}){
 assert.ok(hex(snapshot)&&hex(anterior?.cabeca)&&hex(proximo?.cabeca)&&Number.isSafeInteger(anterior.quantidade)&&anterior.quantidade>=0&&proximo.quantidade===anterior.quantidade+1&&proximo.cabeca!==anterior.cabeca)
 await c.query('BEGIN')
 try{
  const w=await c.query("SELECT 1 FROM evidencia_m08.janelas WHERE id=$1 AND estado='ABERTA' AND inicio<=clock_timestamp() AND fim>clock_timestamp() AND contexto->>'snapshot'=$2 FOR UPDATE",[janela,snapshot])
  if(w.rowCount!==1)throw Error('Janela indisponivel')
  await c.query('INSERT INTO evidencia_m08.checkpoints VALUES($1,$2,0,$3) ON CONFLICT DO NOTHING',[janela,snapshot,zero])
  const r=await c.query('UPDATE evidencia_m08.checkpoints SET quantidade=$5,cabeca=$6 WHERE janela=$1 AND snapshot=$2 AND quantidade=$3 AND cabeca=$4',[janela,snapshot,anterior.quantidade,anterior.cabeca,proximo.quantidade,proximo.cabeca])
  if(r.rowCount!==1)throw Error('Checkpoint concorrente')
  await c.query('COMMIT')
 }catch(e){await c.query('ROLLBACK');throw e}
}
export async function revogarChave(c,fingerprint){
 assert.ok(hex(fingerprint))
 await c.query('INSERT INTO evidencia_m08.revogacoes(fingerprint) VALUES($1) ON CONFLICT DO NOTHING',[fingerprint])
}
function fp(raw){const k=raw?.type==='public'?raw:createPublicKey(raw);return createHash('sha256').update(k.export({type:'spki',format:'der'})).digest('hex')}
// Serialize final supplemental decision against checkpoint and revocation writes.
// Caller must use dedicated client and trusted policy/artifacts, not bundle policy.
export async function consumirPacote(c,args){
 await c.query('BEGIN')
 try{
  await c.query('LOCK TABLE evidencia_m08.revogacoes IN SHARE MODE')
  const {rows:[w]}=await c.query('SELECT *,clock_timestamp() AS agora FROM evidencia_m08.janelas WHERE id=$1 FOR UPDATE',[args.contexto.janela])
  if(!w||w.estado!=='ABERTA')throw Error('Janela indisponivel')
  for(const k of ['janela','destino','backend','frontend','candidato','inventario','snapshot'])if(w.contexto?.[k]!==args.contexto[k])throw Error('Contexto divergente')
  const {rows:[checkpoint]}=await c.query('SELECT quantidade,cabeca FROM evidencia_m08.checkpoints WHERE janela=$1 AND snapshot=$2',[w.id,args.contexto.snapshot])
  const {rows:rev}=await c.query('SELECT fingerprint FROM evidencia_m08.revogacoes')
  const revogadas=new Set(rev.map(r=>r.fingerprint))
  for(const key of Object.values(args.politica.revisores))if(revogadas.has(fp(key)))throw Error('Chave revogada')
  const result=avaliarPacoteSuplementar({...args,now:new Date(w.agora).getTime(),registroJanelas:{[w.id]:{...w.contexto,estado:w.estado,inicio:w.inicio,fim:w.fim}},checkpointTriagem:checkpoint})
  if(result.resultado!=='AGUARDANDO_AUTORIZACAO_INDEPENDENTE')throw Error('Pacote bloqueado')
  const r=await c.query("UPDATE evidencia_m08.janelas SET estado='CONSUMIDA' WHERE id=$1 AND estado='ABERTA' AND fim>clock_timestamp()",[w.id])
  if(r.rowCount!==1)throw Error('Janela indisponivel')
  await c.query('COMMIT')
  return {...result,autorizado:false,consumida:true}
 }catch(e){await c.query('ROLLBACK');return {autorizado:false,resultado:'BLOQUEADO',consumida:false}}
}
