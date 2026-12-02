// Ensaio negativo em container exclusivo, sem acesso ao projeto remoto.
import assert from 'node:assert/strict'
import {spawnSync,execFileSync} from 'node:child_process'
import {mkdtempSync,readFileSync,rmSync} from 'node:fs'
import {tmpdir} from 'node:os'
import {join} from 'node:path'
import {randomBytes} from 'node:crypto'
import {fileURLToPath} from 'node:url'
const dir=mkdtempSync(join(tmpdir(),'magika-guard-'))
const nome='magika-guard-'+randomBytes(6).toString('hex')
const docker=(args,input)=>execFileSync('docker',args,{input,encoding:'utf8',stdio:['pipe','pipe','pipe']})
const psql=(b,u,sql)=>docker(['exec','-i',nome,'psql','-XAt','-U',u,'-d',b,'-v','ON_ERROR_STOP=1'],sql)
try {
 execFileSync(process.execPath,[fileURLToPath(new URL('./gerar-sql-implantacao.mjs',import.meta.url)),dir])
 docker(['run','-d','--rm','--network','none','--name',nome,'-e','POSTGRES_HOST_AUTH_METHOD=trust','-e','POSTGRES_USER=bootstrap','postgres:17'])
 for(let i=0;;i++){
  try{docker(['exec',nome,'pg_isready','-h','127.0.0.1','-p','5432','-U','bootstrap','-d','postgres']);break}
  catch(e){if(i===60)throw e;await new Promise(r=>setTimeout(r,500))}
 }
 psql('postgres','bootstrap','CREATE ROLE postgres LOGIN NOSUPERUSER CREATEROLE CREATEDB BYPASSRLS;')
 psql('postgres','bootstrap','CREATE DATABASE destino_errado;')
 const snapshot=b=>psql(b,'bootstrap',"SELECT md5(COALESCE(string_agg(x,E'\\n' ORDER BY x),'')) FROM (SELECT rolname||':'||rolsuper FROM pg_roles UNION ALL SELECT nspname||':'||pg_get_userbyid(nspowner) FROM pg_namespace UNION ALL SELECT n.nspname||'.'||c.relname||':'||coalesce(c.relacl::text,'') FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname NOT LIKE 'pg_%' AND n.nspname<>'information_schema') t(x);")
 for(const [b,u,erro] of [['destino_errado','postgres','Identidade administrativa inesperada'],['postgres','bootstrap','Identidade administrativa inesperada'],['postgres','postgres','CANDIDATO BLOQUEADO:']]){
  const antes=snapshot(b)
  for(const modo of ['aplicar','reverter']){
   const sql=readFileSync(join(dir,modo+'.sql'),'utf8')
   const r=spawnSync('docker',['exec','-i',nome,'psql','-XAt','-U',u,'-d',b,'-v','ON_ERROR_STOP=1'],{input:sql,encoding:'utf8'})
   assert.equal(r.status,3,r.stderr)
   assert.ok(r.stderr.includes(erro),r.stderr)
   assert.equal(snapshot(b),antes,'Catalogo alterado apos bloqueio')
   console.log('OK '+modo+' / '+b+' / '+u+' / '+erro)
  }
 }
}finally{
 try{docker(['rm','-f',nome])}catch{}
 rmSync(dir,{recursive:true,force:true})
}
