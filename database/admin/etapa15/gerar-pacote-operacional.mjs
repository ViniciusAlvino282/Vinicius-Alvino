// Pacote operacional offline. Nao executa SQL nem abre conexoes.
import assert from 'node:assert/strict'
import {createHash} from 'node:crypto'
import {readFileSync,mkdirSync,writeFileSync} from 'node:fs'
import {resolve} from 'node:path'
import {pathToFileURL} from 'node:url'
import {migrations,sqlAtomico} from '../../tests/ensaiar_candidato_workers_etapa15.mjs'
const root=new URL('../../../',import.meta.url)
export const bloqueio="DO $$ BEGIN RAISE EXCEPTION 'PACOTE OPERACIONAL BLOQUEADO: exige autorizacao e preflight externo'; END $$;"
const hash=s=>createHash('sha256').update(s).digest('hex')
export function gerarPacote(){
 assert.equal(migrations.length,11)
 assert.equal(new Set(migrations).size,11)
 const entradas=migrations.map(nome=>{
  const path='database/migrations/'+nome+'.sql'
  const raw=readFileSync(new URL(path,root))
  const atomico=sqlAtomico(raw.toString('utf8'))
  assert.ok(atomico.startsWith('BEGIN;\n')&&atomico.endsWith('COMMIT;\n'))
  return {path,sha256:hash(raw),corpo:atomico.slice(7,-8)}
 })
 const preflight=readFileSync(new URL('./preflight-contratos-workers.sql',import.meta.url),'utf8')
 const sql='BEGIN;\n'+bloqueio+'\nSET LOCAL lock_timeout = \'5s\';\nSET LOCAL statement_timeout = \'120s\';\n'+entradas.map(e=>'\n-- '+e.path+'\n'+e.corpo).join('\n')+'\nDO $check$ BEGIN IF EXISTS (SELECT 1 FROM ('+preflight.trim().replace(/;$/,'')+") AS contratos WHERE resultado <> 'OK') THEN RAISE EXCEPTION 'Contratos operacionais incompatíveis'; END IF; END $check$;\nCOMMIT;\n"
 return {sql,manifesto:{status:'BLOQUEADO',referenciaHomologada:'3c45aeee94588e547a690f7adf5aa3890fd5d7e2',migrations:entradas.map(({path,sha256})=>({path,sha256})),sha256:hash(sql)}}
}
if(process.argv[1]&&import.meta.url===pathToFileURL(resolve(process.argv[1])).href){
 const out=process.argv[2];assert.ok(out,'Informe diretorio de revisao')
 const {sql,manifesto}=gerarPacote()
 mkdirSync(out,{recursive:true})
 writeFileSync(resolve(out,'operacional.sql'),sql,{flag:'wx'})
 writeFileSync(resolve(out,'manifesto.json'),JSON.stringify(manifesto,null,2)+'\n',{flag:'wx'})
}
