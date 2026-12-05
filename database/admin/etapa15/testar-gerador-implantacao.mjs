import assert from 'node:assert/strict'
import {execFileSync,spawnSync} from 'node:child_process'
import {mkdtempSync,readFileSync,rmSync} from 'node:fs'
import {tmpdir} from 'node:os'
import {join} from 'node:path'
import {fileURLToPath} from 'node:url'
const dir=mkdtempSync(join(tmpdir(),'magika-sql-'))
const gerador=fileURLToPath(new URL('./gerar-sql-implantacao.mjs',import.meta.url))
try{
 execFileSync(process.execPath,[gerador,dir])
 for(const modo of ['aplicar','reverter']){
  const sql=readFileSync(join(dir,modo+'.sql'),'utf8')
  assert.match(sql,/BEGIN;/)
  assert.match(sql,/COMMIT;\s*$/)
  assert.equal(sql.split("RAISE EXCEPTION 'CANDIDATO BLOQUEADO:").length,2)
  assert.ok(sql.indexOf('CANDIDATO BLOQUEADO:')<sql.indexOf('GRANT magika_executor_notificacoes TO postgres'))
  assert.match(sql,/WITH ADMIN FALSE, INHERIT TRUE, SET TRUE GRANTED BY postgres;/)
  assert.match(sql,/REVOKE magika_executor_notificacoes FROM postgres GRANTED BY postgres;/)
  assert.doesNotMatch(sql,/magika_concorrencia_/)
 }
 assert.notEqual(spawnSync(process.execPath,[gerador,dir]).status,0,'Sobrescrita deve falhar')
 console.log('OK geracao offline, guard estatico e protecao contra sobrescrita')
}finally{rmSync(dir,{recursive:true,force:true})}


import {gerarPacote,bloqueio,migrationsM08} from './gerar-pacote-operacional.mjs'
const {sql,manifesto}=gerarPacote({incluirComposicaoH1:true,incluirM08:true})
assert.deepEqual(manifesto,JSON.parse(readFileSync(new URL('./manifesto-pacote-m08.json',import.meta.url),'utf8')))
assert.equal(manifesto.status,'BLOQUEADO')
assert.equal(manifesto.modoInicial,'legado')
assert.equal(sql.split(bloqueio).length,2)
assert.ok(sql.indexOf(bloqueio)<sql.indexOf('DO $identidade_m08$'))
const caminhos=manifesto.migrations.map(e=>e.path)
const primeiro=caminhos.indexOf(migrationsM08[0])
assert.deepEqual(caminhos.slice(primeiro,primeiro+3),migrationsM08)
assert.equal(caminhos[primeiro-1],'gerado/recompor-gerador-pos-h1-m08.sql')
assert.ok(caminhos.indexOf('database/admin/etapa15/candidata-rpc-workers-operacionais.sql')<primeiro)
assert.ok(caminhos.indexOf('database/admin/etapa15/privilegios-pos-h1-m08.sql')>primeiro+2)
assert.throws(()=>gerarPacote({incluirM08:true}),/exige a cadeia H1/)
console.log('OK manifesto canônico, ordem e bloqueio do pacote M08')
