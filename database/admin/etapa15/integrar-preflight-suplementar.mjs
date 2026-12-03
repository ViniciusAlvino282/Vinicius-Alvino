import {createHash} from 'node:crypto'
import {avaliarPacoteSuplementar} from './avaliar-pacote-suplementar-v2.mjs'
// Adapter for future controlled integration. Receives bytes from trusted preflight
// runner, not a replacement preflight or a production execution command.
export function avaliarComPreflight(args,bytes){
 try{
  if(!Buffer.isBuffer(bytes)||bytes.length<1||bytes.length>16*1024*1024)throw Error('artefato')
  const p=JSON.parse(bytes.toString('utf8')),i=p.identidade
  const h=createHash('sha256').update(bytes).digest('hex')
  const e=args.evidencias.filter(x=>x.tipo==='portao'&&x.sujeito==='preflight')
  if(e.length!==1||e[0].artefato!==h||p.autorizado!==false||p.catalogoComparado!==true||p.privilegiosComparados!==true||i?.tls!==true||i?.leitura!=='on'||i?.preflight?.resultado!=='COMPATIVEL_COM_REFERENCIA'||p.destino?.projectRef!==args.contexto.destino)throw Error('preflight')
  return avaliarPacoteSuplementar(args)
 }catch{return {autorizado:false,resultado:'BLOQUEADO',bloqueios:['preflight_nao_vinculado']}}
}
