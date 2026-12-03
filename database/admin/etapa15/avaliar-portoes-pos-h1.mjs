import {readFileSync} from 'node:fs'
import {resolve} from 'node:path'
import {pathToFileURL} from 'node:url'
import {gerarCandidatoPosH1} from './gerar-candidato-pos-h1.mjs'

const portoes=[
 'preflight_direto','identidade_destino','backup_restauravel','consumidores_suspensos',
 'sem_leases_ativos','cron_suspenso','triagem_sem_deriva','administrador_restrito',
 'runtime_appsmith','autorizacao_explicita'
]

export function avaliarPortoes(registro={}){
 const {manifesto}=gerarCandidatoPosH1()
 const referenciaValida=registro.sha256===manifesto.sha256
 const evidencias=portoes.map(portao=>{
  const evidencia=Object.hasOwn(registro.portoes??{},portao)?registro.portoes[portao]:null
  const registrada=referenciaValida && evidencia?.status==='APROVADO'
   && typeof evidencia.referencia==='string' && evidencia.referencia.trim().length>0
  return {portao,status:registrada?'DECLARADO':'PENDENTE',referencia:registrada?evidencia.referencia:null}
 })
 return {parecer:'NO-GO',varianteBloqueada:true,sha256:manifesto.sha256,referenciaValida,evidencias}
}

if(process.argv[1]&&import.meta.url===pathToFileURL(resolve(process.argv[1])).href){
 const registro=process.argv[2]?JSON.parse(readFileSync(process.argv[2],'utf8')):{}
 console.log(JSON.stringify(avaliarPortoes(registro),null,2))
 process.exitCode=2
}
