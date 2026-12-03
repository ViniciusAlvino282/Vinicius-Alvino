import assert from 'node:assert/strict'
import {createHash} from 'node:crypto'
import {mkdirSync,readFileSync,writeFileSync} from 'node:fs'
import {resolve} from 'node:path'
import {pathToFileURL} from 'node:url'
import {gerarCandidatoEvidenciasNotificacao} from './gerar-candidato-evidencias-notificacao.mjs'

const hash=texto=>createHash('sha256').update(texto).digest('hex')
const path='database/admin/etapa15/candidata-registro-evidencias-notificacao-pos-h1.sql'

export function gerarCandidatoRegistroEvidenciasNotificacao(){
 const base=gerarCandidatoEvidenciasNotificacao()
 assert.equal(base.manifesto.etapas.length,48)
 assert.equal(base.manifesto.sha256,hash(base.sql))
 const etapa=readFileSync(new URL('../../../'+path,import.meta.url),'utf8').replace(/\r\n/g,'\n')
 assert.ok(etapa.startsWith('BEGIN;\n')&&etapa.endsWith('COMMIT;\n'))
 const sql=base.sql.slice(0,-8)+etapa.slice(7)
 return {sql,manifesto:{...base.manifesto,referencia:base.manifesto.sha256,
  etapas:[...base.manifesto.etapas,{path,sha256:hash(etapa)}],sha256:hash(sql)}}
}

if(process.argv[1]&&import.meta.url===pathToFileURL(resolve(process.argv[1])).href){
 assert.equal(process.argv.length,3,'Informe um diretorio de revisao')
 const {sql,manifesto}=gerarCandidatoRegistroEvidenciasNotificacao()
 const destino=resolve(process.argv[2])
 mkdirSync(destino,{recursive:true})
 writeFileSync(resolve(destino,'candidato-registro-evidencias-notificacao.sql'),sql,{flag:'wx'})
 writeFileSync(resolve(destino,'manifesto-registro-evidencias-notificacao.json'),JSON.stringify(manifesto,null,2)+'\n',{flag:'wx'})
}
