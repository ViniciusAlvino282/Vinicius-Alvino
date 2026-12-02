import test from 'node:test'
import assert from 'node:assert/strict'
import {mkdtempSync,writeFileSync,rmSync} from 'node:fs'
import {tmpdir} from 'node:os'
import {join} from 'node:path'
import {validarDestinoDeclarado} from '../database/admin/etapa15/validar-destino-implantacao.mjs'
import {configurarConexaoPreflight} from '../database/admin/etapa15/verificar-servidor-implantacao.mjs'
test('pooler usa TLS estrito e somente coleta; direta preserva startup read-only',()=>{
 const ref='zdxrznerbxxdxdhlhmle'
 const base={projectRef:ref,apiUrl:'https://'+ref+'.supabase.co/',dbHost:'db.'+ref+'.supabase.co',dbPort:5432,dbName:'postgres',dbUser:'postgres',tlsMode:'verify-full'}
 const pool=validarDestinoDeclarado({...base,dbHost:'aws-1-us-west-2.pooler.supabase.com',dbUser:'postgres.'+ref})
 const direto=validarDestinoDeclarado(base)
 const dir=mkdtempSync(join(tmpdir(),'magika-pooler-'))
 try{
  const ca=join(dir,'ca.crt');writeFileSync(ca,'fixture-only')
  const e={MAGIKA_DB_PASSWORD:'fixture-only',MAGIKA_DB_CA_FILE:ca}
  assert.throws(()=>configurarConexaoPreflight(pool,e),/somente para coleta/)
  const cfg=configurarConexaoPreflight(pool,e,{coleta:true})
  assert.deepEqual(cfg.ssl,{ca:'fixture-only',rejectUnauthorized:true,servername:pool.dbHost})
  assert.equal(cfg.user,'postgres.'+ref)
  assert.equal(cfg.options,undefined)
  assert.equal(cfg.statement_timeout,undefined)
  assert.equal(cfg.query_timeout,20000)
  assert.equal(configurarConexaoPreflight(direto,e).options,'-c default_transaction_read_only=on')
  assert.throws(()=>configurarConexaoPreflight(pool,{...e,MAGIKA_DB_CA_FILE:''},{coleta:true}))
  assert.throws(()=>configurarConexaoPreflight(pool,{...e,MAGIKA_DB_PASSWORD:''},{coleta:true}))
 }finally{rmSync(dir,{recursive:true,force:true})}
})
