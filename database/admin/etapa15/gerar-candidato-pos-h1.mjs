import assert from 'node:assert/strict'
import {createHash} from 'node:crypto'
import {readFileSync,mkdirSync,writeFileSync} from 'node:fs'
import {resolve} from 'node:path'
import {pathToFileURL} from 'node:url'
import {gerarPacote,bloqueio} from './gerar-pacote-operacional.mjs'

const baseEsperada='dbb034e4ddaf55a98da92b0d5e32328e384adcb28cdd4699586d4c594b428626'
const caminho='database/admin/etapa15/candidata-protecao-notificacoes-pos-h1.sql'
const hash=texto=>createHash('sha256').update(texto).digest('hex')

export function gerarCandidatoPosH1(){
 const base=gerarPacote({incluirComposicaoH1:true})
 assert.equal(hash(base.sql),baseEsperada,'Pacote H1 diverge da referencia homologada')
 assert.ok(base.sql.startsWith('BEGIN;\n'+bloqueio+'\n'))
 assert.ok(base.sql.endsWith('\nCOMMIT;\n'))
 const adicional=readFileSync(new URL('../../../'+caminho,import.meta.url),'utf8').replace(/\r\n/g,'\n')
 assert.ok(adicional.endsWith('\nCOMMIT;\n'))
 // Preserva a transacao e o bloqueio inicial do H1, alem da restricao de laboratorio da etapa extra.
 const sql=base.sql.slice(0,-8)+'\nSET LOCAL search_path TO DEFAULT;\n'+adicional.replace(/^([^-\n]*--[^\n]*\n)BEGIN;\n/,'$1')
 const manifesto={
  status:'BLOQUEADO',
  aptoParaImplantacao:false,
  base:{sha256:baseEsperada,migrations:base.manifesto.migrations},
  adicional:{path:caminho,sha256:hash(adicional)},
  normalizacaoEntradas:'UTF-8/LF',
  sha256:hash(sql)
 }
 return {sql,manifesto}
}

if(process.argv[1]&&import.meta.url===pathToFileURL(resolve(process.argv[1])).href){
 assert.equal(process.argv.length,3,'Informe apenas o diretorio de revisao')
 const {sql,manifesto}=gerarCandidatoPosH1()
 const destino=resolve(process.argv[2])
 mkdirSync(destino,{recursive:true})
 writeFileSync(resolve(destino,'candidato-pos-h1.sql'),sql,{flag:'wx'})
 writeFileSync(resolve(destino,'manifesto-pos-h1.json'),JSON.stringify(manifesto,null,2)+'\n',{flag:'wx'})
}
