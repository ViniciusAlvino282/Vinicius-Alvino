// Pacote operacional offline. Nao executa SQL nem abre conexoes.
import assert from 'node:assert/strict'
import {createHash} from 'node:crypto'
import {readFileSync,mkdirSync,writeFileSync} from 'node:fs'
import {resolve} from 'node:path'
import {pathToFileURL} from 'node:url'
import {migrations,sqlAtomico} from '../../tests/ensaiar_candidato_workers_etapa15.mjs'
import {migrationsIntegracao,isolamentoCrm,isolamentoConsultas} from '../../tests/trilha_integracao_etapa15.mjs'
const root=new URL('../../../',import.meta.url)
export const bloqueio="DO $$ BEGIN RAISE EXCEPTION 'PACOTE OPERACIONAL BLOQUEADO: exige autorizacao e preflight externo'; END $$;"
const hash=s=>createHash('sha256').update(s).digest('hex')
export function gerarPacote({incluirPoliticaTentativas=false,incluirComposicaoH1=false}={}){
 assert.equal(migrations.length,11)
 assert.equal(new Set(migrations).size,11)
 assert.ok(!(incluirPoliticaTentativas&&incluirComposicaoH1),'Variantes incompatíveis')
 const caminhos=migrations.map(nome=>'database/migrations/'+nome+'.sql')
 if(incluirComposicaoH1) caminhos.push(migrationsIntegracao[0],isolamentoCrm,...migrationsIntegracao.slice(1),isolamentoConsultas,
  'database/admin/etapa15/candidata-identidade-worker.sql',
  'database/admin/etapa15/candidata-identidade-escopo-composto.sql',
  'database/admin/etapa15/candidata-consulta-tentativas-esgotadas.sql',
  'database/admin/etapa15/candidata-tentativas-criacao-h1.sql',
  'database/admin/etapa15/candidata-rpc-workers-operacionais.sql')
 if(incluirPoliticaTentativas)caminhos.push('database/admin/etapa15/candidata-limite-tentativas-aplicar.sql')
 const entradas=caminhos.map(path=>{
  const arquivo=readFileSync(new URL(path,root))
  const raw=incluirComposicaoH1?Buffer.from(arquivo.toString('utf8').replace(/\r\n/g,'\n')):arquivo
  const atomico=sqlAtomico(raw.toString('utf8'))
  assert.ok(atomico.startsWith('BEGIN;\n')&&atomico.endsWith('COMMIT;\n'))
  return {path,sha256:hash(raw),corpo:atomico.slice(7,-8)}
 })
 const preflight=readFileSync(new URL('./preflight-contratos-workers.sql',import.meta.url),'utf8')
 const separador=incluirComposicaoH1?'\nSET LOCAL search_path TO DEFAULT;\n':'\n'
 const sql='BEGIN;\n'+bloqueio+'\nSET LOCAL lock_timeout = \'5s\';\nSET LOCAL statement_timeout = \'120s\';\n'+entradas.map(e=>'\n-- '+e.path+'\n'+e.corpo).join(separador)+'\nDO $check$ BEGIN IF EXISTS (SELECT 1 FROM ('+(incluirComposicaoH1?preflight.replace(/\r\n/g,'\n'):preflight).trim().replace(/;$/,'')+") AS contratos WHERE resultado <> 'OK') THEN RAISE EXCEPTION 'Contratos operacionais incompatíveis'; END IF; END $check$;\nCOMMIT;\n"
 const manifesto={status:'BLOQUEADO',referenciaHomologada:incluirComposicaoH1?'efc7a26e8a00aea1c788695bf69b758cb3ad0f54':'07baad96d527e8975782fcb52a3d6c51595a07b7',
  politicaTentativas:incluirComposicaoH1?'CANDIDATA_COMPOSTA_H1':incluirPoliticaTentativas?'CANDIDATA_NAO_LIBERADA':'NAO_INCLUIDA',
  migrations:entradas.map(({path,sha256})=>({path,sha256})),sha256:hash(sql)}
 if(incluirComposicaoH1)manifesto.normalizacaoEntradas='UTF-8/LF'
 return {sql,manifesto}
}
if(process.argv[1]&&import.meta.url===pathToFileURL(resolve(process.argv[1])).href){
 const out=process.argv[2];assert.ok(out,'Informe diretorio de revisao')
 const opcao=process.argv[3]
 assert.ok(opcao===undefined||opcao==='--composicao-h1','Opção desconhecida')
 const {sql,manifesto}=gerarPacote({incluirComposicaoH1:opcao==='--composicao-h1'})
 mkdirSync(out,{recursive:true})
 writeFileSync(resolve(out,'operacional.sql'),sql,{flag:'wx'})
 writeFileSync(resolve(out,'manifesto.json'),JSON.stringify(manifesto,null,2)+'\n',{flag:'wx'})
}
