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
