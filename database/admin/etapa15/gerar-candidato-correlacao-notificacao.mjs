import assert from 'node:assert/strict'
import {createHash} from 'node:crypto'
import {mkdirSync,readFileSync,writeFileSync} from 'node:fs'
import {resolve} from 'node:path'
import {pathToFileURL} from 'node:url'
import {gerarCandidatoAdministrativo} from './gerar-candidato-administrativo-pos-h1.mjs'

const hash=texto=>createHash('sha256').update(texto).digest('hex')
const path='database/admin/etapa15/candidata-tentativas-notificacao-pos-h1.sql'

export function gerarCandidatoCorrelacaoNotificacao(){
 const base=gerarCandidatoAdministrativo()
 assert.equal(base.manifesto.sha256,'79d926d77cb90f44bfb2710920743825a7055e6602692f278850053c554c1254')
 const etapa=readFileSync(new URL('../../../'+path,import.meta.url),'utf8').replace(/\r\n/g,'\n')
 assert.ok(etapa.startsWith('BEGIN;\n')&&etapa.endsWith('COMMIT;\n'))
 const sql=base.sql.slice(0,-8)+etapa.slice(7)
 return {sql,manifesto:{...base.manifesto,referencia:base.manifesto.sha256,
  etapas:[...base.manifesto.etapas,{path,sha256:hash(etapa)}],sha256:hash(sql)}}
}

if(process.argv[1]&&import.meta.url===pathToFileURL(resolve(process.argv[1])).href){
 assert.equal(process.argv.length,3,'Informe um diretorio de revisao')
 const {sql,manifesto}=gerarCandidatoCorrelacaoNotificacao()
 const destino=resolve(process.argv[2])
 mkdirSync(destino,{recursive:true})
 writeFileSync(resolve(destino,'candidato-correlacao-notificacao.sql'),sql,{flag:'wx'})
 writeFileSync(resolve(destino,'manifesto-correlacao-notificacao.json'),JSON.stringify(manifesto,null,2)+'\n',{flag:'wx'})
}
