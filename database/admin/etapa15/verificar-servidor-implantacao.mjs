import {gerarPacote} from './gerar-pacote-operacional.mjs'
import {inventariarPreflight,avaliarPreflight,resumirInventario} from './inventario-preflight-pos-h1.mjs'
// Preflight autenticado, somente leitura. Nunca autoriza DDL.
import assert from 'node:assert/strict'
import {readFileSync} from 'node:fs'
import {Client} from 'pg'
import {hostSessionPooler,validarDestinoDeclarado} from './validar-destino-implantacao.mjs'
import {pathToFileURL} from 'node:url'
import {comparar} from './comparar-catalogo.mjs'
import {compararPrivilegios} from './comparar-privilegios.mjs'
export function validarIdentidade(r){
 assert.equal(r.banco,'postgres')
 assert.equal(r.papel,'postgres')
 assert.equal(r.sessao,'postgres')
 assert.equal(r.rolsuper,false)
 assert.equal(r.rolcreaterole,true)
 assert.equal(r.rolcreatedb,true)
 assert.equal(r.rolbypassrls,true)
 assert.equal(r.leitura,'on')
 assert.equal(r.tls,true)
 assert.ok(r.versao>=170000&&r.versao<180000,'Versao PostgreSQL divergente')

}
export async function consultarIdentidade(client,{compararCatalogo=false,referenciaOperacional,coleta=false,m08=false}={}){
 try{
 await client.connect()
 await client.query('BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY')
 const {rows:[r]}=await client.query("SELECT current_database() banco,current_user papel,session_user sessao,current_setting('server_version_num')::int versao,current_setting('transaction_read_only') AS leitura, (SELECT ssl FROM pg_stat_ssl WHERE pid=pg_backend_pid()) AS tls,rolsuper,rolcreaterole,rolcreatedb,rolbypassrls FROM pg_roles WHERE rolname=current_user")
 validarIdentidade(r)
 if(compararCatalogo){
  await comparar(client)
  await compararPrivilegios(client)
 }
 let preflight
 if(referenciaOperacional || coleta){
  const leitura=await inventariarPreflight(client)
  preflight=coleta?{
   autorizado:false,resultado:'AGUARDANDO_REVISAO_INDEPENDENTE',evidencias:resumirInventario(leitura.inventario),
   migrations:leitura.inventario.migrations,historico:leitura.historico,semTitular:leitura.semTitular
  }:avaliarPreflight(leitura,referenciaOperacional)
 }
 const diagnosticoM08=m08?(await client.query(readFileSync(new URL('./preflight-notificacoes-m08.sql',import.meta.url),'utf8')
  .replace(/^BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY;\s*/,'').replace(/ROLLBACK;\s*$/,''))).rows[0].m08:undefined
 await client.query('ROLLBACK')
 return {...r,...(preflight?{preflight}:{}),...(m08?{m08:diagnosticoM08}:{})}
 }finally{await client.end()}
}
// O Session Pooler aceita a coleta, iniciada por BEGIN REPEATABLE READ READ ONLY.
export function configurarConexaoPreflight(destino,e,{coleta=false,referenciaOperacional=false}={}){
 const pooler=destino.dbHost===hostSessionPooler
 assert.ok(!pooler||coleta||referenciaOperacional,'Session Pooler exige coleta ou referencia operacional revisada')
 assert.ok(e.MAGIKA_DB_PASSWORD,'Credencial ausente')
 assert.ok(e.MAGIKA_DB_CA_FILE,'CA confiavel do projeto obrigatoria')
 return {host:destino.dbHost,port:destino.dbPort,database:destino.dbName,user:destino.dbUser,password:e.MAGIKA_DB_PASSWORD,
  ssl:{ca:readFileSync(e.MAGIKA_DB_CA_FILE,'utf8'),rejectUnauthorized:true,servername:destino.dbHost},
  connectionTimeoutMillis:10000,query_timeout:20000,
  ...(pooler?{}:{statement_timeout:15000,options:'-c default_transaction_read_only=on'})}
}
export function codigoSaidaPreflight({coleta,resultado}){
 if(coleta){
  assert.equal(resultado,'AGUARDANDO_REVISAO_INDEPENDENTE','Coleta nao concluida com sucesso')
  return 2
 }
 return resultado==='COMPATIVEL_COM_REFERENCIA'?0:1
}

export async function main(e=process.env,{coleta=false,m08=false}={}){
const destino=validarDestinoDeclarado({projectRef:e.MAGIKA_PROJECT_REF,apiUrl:e.MAGIKA_API_URL,dbHost:e.MAGIKA_DB_HOST,dbPort:e.MAGIKA_DB_PORT,dbName:e.MAGIKA_DB_NAME,dbUser:e.MAGIKA_DB_USER,tlsMode:e.MAGIKA_DB_TLS_MODE})
const candidatas=gerarPacote({incluirComposicaoH1:true,incluirM08:m08}).manifesto.migrations.flatMap(({path})=>/\/migrations\/(\d+)_/.exec(path)?.slice(1)??[])
let referenciaOperacional
if(!coleta){
 assert.ok(e.MAGIKA_PREFLIGHT_REFERENCIA,'Informe o inventário operacional revisado')
 referenciaOperacional=JSON.parse(readFileSync(e.MAGIKA_PREFLIGHT_REFERENCIA,'utf8'))
 assert.deepEqual(referenciaOperacional.candidatas,candidatas,'Sequência candidata diverge do manifesto selecionado')
}
const client=new Client(configurarConexaoPreflight(destino,e,{coleta,referenciaOperacional:Boolean(referenciaOperacional)}))
const r=await consultarIdentidade(client,{compararCatalogo:true,referenciaOperacional,coleta,m08})
if(coleta)r.preflight.candidatas=candidatas
process.exitCode=codigoSaidaPreflight({coleta,resultado:r.preflight.resultado})
 console.log(JSON.stringify({destino,identidade:r,autorizado:false,catalogoComparado:true,privilegiosComparados:true}))
}
if(process.argv[1] && import.meta.url===pathToFileURL(process.argv[1]).href){
 try {
  const args=process.argv.slice(2)
  assert.ok(new Set(args).size===args.length&&args.every(a=>['--coleta','--m08'].includes(a)),'Argumentos de preflight inválidos')
  await main(process.env,{coleta:args.includes('--coleta'),m08:args.includes('--m08')})
 }
 catch(erro){
  const codigo=typeof erro.code==='string'&&/^[A-Z0-9_]+$/.test(erro.code)?erro.code:'PREFLIGHT_FALHOU'
  console.error(JSON.stringify({autorizado:false,resultado:'BLOQUEADO',codigo}))
  process.exitCode=1
 }
}
