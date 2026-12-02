// TLS real em PostgreSQL descartavel, sem credenciais remotas.
import assert from 'node:assert/strict'
import {execFileSync} from 'node:child_process'
import {mkdtempSync,readFileSync,rmSync,chmodSync} from 'node:fs'
import {tmpdir} from 'node:os'
import {join} from 'node:path'
import {randomBytes} from 'node:crypto'
import {Client} from 'pg'
import {consultarIdentidade} from './verificar-servidor-implantacao.mjs'
const dir=mkdtempSync(join(tmpdir(),'magika-tls-'))
const nome='magika-tls-'+randomBytes(6).toString('hex')
const cmd=(bin,args,input)=>execFileSync(bin,args,{input,encoding:'utf8',stdio:['pipe','pipe','pipe']})
const docker=(args,input)=>cmd('docker',args,input)
const openssl=args=>cmd('openssl',args)
const password=randomBytes(24).toString('hex')
const psql=sql=>docker(['exec','-i',nome,'psql','-XAt','-U','bootstrap','-d','postgres','-v','ON_ERROR_STOP=1'],sql)
try{
 for(const ca of ['ca','outra']){
  openssl(['req','-x509','-newkey','rsa:2048','-nodes','-days','1','-subj','/CN=Magika '+ca,'-keyout',join(dir,ca+'.key'),'-out',join(dir,ca+'.crt')])
 }
 openssl(['req','-newkey','rsa:2048','-nodes','-subj','/CN=localhost','-addext','subjectAltName=DNS:localhost,IP:127.0.0.1','-keyout',join(dir,'server.key'),'-out',join(dir,'server.csr')])
 openssl(['x509','-req','-in',join(dir,'server.csr'),'-CA',join(dir,'ca.crt'),'-CAkey',join(dir,'ca.key'),'-CAcreateserial','-days','1','-copy_extensions','copy','-out',join(dir,'server.crt')])
 chmodSync(join(dir,'server.key'),0o600)
 docker(['run','-d','--rm','--name',nome,'-p','127.0.0.1::5432','-e','POSTGRES_USER=bootstrap','-e','POSTGRES_HOST_AUTH_METHOD=trust','postgres:17'])
 for(let i=0;;i++){
  try{docker(['exec',nome,'pg_isready','-h','127.0.0.1','-p','5432','-U','bootstrap','-d','postgres']);break}
  catch(e){if(i===60)throw e;await new Promise(r=>setTimeout(r,500))}
 }
 psql("CREATE ROLE postgres LOGIN NOSUPERUSER CREATEDB CREATEROLE BYPASSRLS PASSWORD '"+password+"';")
 docker(['cp',join(dir,'server.crt'),nome+':/tmp/magika-server.crt'])
 docker(['cp',join(dir,'server.key'),nome+':/tmp/magika-server.key'])
 docker(['exec','-u','root',nome,'sh','-c','chown postgres:postgres /tmp/magika-server.* && chmod 600 /tmp/magika-server.key'])
 psql("ALTER SYSTEM SET ssl_cert_file='/tmp/magika-server.crt';")
 psql("ALTER SYSTEM SET ssl_key_file='/tmp/magika-server.key';")
 psql("ALTER SYSTEM SET ssl='on';")
 psql('SELECT pg_reload_conf();')
 const port=Number(docker(['port',nome,'5432/tcp']).trim().split(':').at(-1))
 const ca=readFileSync(join(dir,'ca.crt'),'utf8')
 const config={host:'127.0.0.1',port,database:'postgres',user:'postgres',password,connectionTimeoutMillis:5000,statement_timeout:5000,options:'-c default_transaction_read_only=on'}
 const criar=(ssl)=>new Client({...config,ssl})
 const confiavel={ca,rejectUnauthorized:true,servername:'localhost'}
 let identidade
 for(let i=0;;i++){
  try{identidade=await consultarIdentidade(criar(confiavel));break}
  catch(e){if(i===20)throw e;await new Promise(r=>setTimeout(r,250))}
 }
 assert.equal(identidade.tls,true)
 assert.equal(identidade.leitura,'on')
 console.log('OK TLS confiavel e identidade administrativa')
 await assert.rejects(()=>consultarIdentidade(criar({...confiavel,ca:readFileSync(join(dir,'outra.crt'),'utf8')})),/certificate|issuer|verify/i)
 console.log('OK CA incorreta rejeitada')
 await assert.rejects(()=>consultarIdentidade(criar({...confiavel,servername:'destino-incorreto.invalid'})),/hostname|altname|certificate/i)
 console.log('OK hostname incorreto rejeitado')
 await assert.rejects(()=>consultarIdentidade(criar(false)),{name:'AssertionError'})
 console.log('OK sessao sem TLS rejeitada')
 const c=criar(confiavel)
 try{
  await c.connect()
  await c.query('BEGIN READ ONLY')
  await assert.rejects(()=>c.query('CREATE TABLE public.magika_teste_escrita(id integer)'),{code:'25006'})
  await c.query('ROLLBACK')
 }finally{await c.end()}
 assert.equal(psql("SELECT to_regclass('public.magika_teste_escrita') IS NULL;").trim(),'t')
 console.log('OK DDL rejeitado em transacao somente leitura')
}finally{
 try{docker(['rm','-f',nome])}catch{}
 rmSync(dir,{recursive:true,force:true})
}
