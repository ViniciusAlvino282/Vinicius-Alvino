import assert from 'node:assert/strict'
import {createHash} from 'node:crypto'
import {mkdirSync,readFileSync,writeFileSync} from 'node:fs'
import {resolve} from 'node:path'
import {pathToFileURL} from 'node:url'
import {gerarCandidatoPosH1} from './gerar-candidato-pos-h1.mjs'

const hash=texto=>createHash('sha256').update(texto).digest('hex')
const referencia='12aed39834865bb72d98b5e31edb501814d74b4243188f1aad6a54e5424c18cb'
const path='database/revisoes/crm_atualizar_usuario_acesso_revalidacao.sql'

export function gerarCandidatoAdministrativo(){
 const base=gerarCandidatoPosH1()
 assert.equal(hash(base.sql),referencia)
 const fonte=readFileSync(new URL('../../../'+path,import.meta.url),'utf8').replace(/\r\n/g,'\n')
 const corpo=fonte.replace(/^begin;\n/im,'').replace(/\ncommit;\s*$/i,'\n')
 assert.notEqual(fonte,corpo)
 assert.equal((fonte.match(/^(?:begin|commit);$/gim)??[]).length,2)
 const sql=base.sql.slice(0,-8)+'\nSET LOCAL search_path TO DEFAULT;\n'+corpo+'COMMIT;\n'
 return {sql,manifesto:{status:'BLOQUEADO',aptoParaImplantacao:false,normalizacaoEntradas:'UTF-8/LF',
  referencia,etapas:[...base.manifesto.base.migrations,base.manifesto.adicional,{path,sha256:hash(fonte)}],sha256:hash(sql)}}
}

if(process.argv[1]&&import.meta.url===pathToFileURL(resolve(process.argv[1])).href){
 assert.equal(process.argv.length,3,'Informe um diretorio de revisao')
 const {sql,manifesto}=gerarCandidatoAdministrativo()
 mkdirSync(process.argv[2],{recursive:true})
 writeFileSync(resolve(process.argv[2],'candidato-administrativo.sql'),sql,{flag:'wx'})
 writeFileSync(resolve(process.argv[2],'manifesto-administrativo.json'),JSON.stringify(manifesto,null,2)+'\n',{flag:'wx'})
}
