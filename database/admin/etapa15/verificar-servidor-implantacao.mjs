// Preflight autenticado, somente leitura. Nunca autoriza DDL.
import assert from 'node:assert/strict'
import {readFileSync} from 'node:fs'
import {Client} from 'pg'
import {validarDestinoDeclarado} from './validar-destino-implantacao.mjs'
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
export async function consultarIdentidade(client,{compararCatalogo=false}={}){
 try{
 await client.connect()
 await client.query('BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY')
 const {rows:[r]}=await client.query("SELECT current_database() banco,current_user papel,session_user sessao,current_setting('server_version_num')::int versao,current_setting('transaction_read_only') AS leitura, (SELECT ssl FROM pg_stat_ssl WHERE pid=pg_backend_pid()) AS tls,rolsuper,rolcreaterole,rolcreatedb,rolbypassrls FROM pg_roles WHERE rolname=current_user")
 validarIdentidade(r)
 if(compararCatalogo){
  await comparar(client)
  await compararPrivilegios(client)
 }
 await client.query('ROLLBACK')
 return r
 }finally{await client.end()}
}
export async function main(e=process.env){
const destino=validarDestinoDeclarado({projectRef:e.MAGIKA_PROJECT_REF,apiUrl:e.MAGIKA_API_URL,dbHost:e.MAGIKA_DB_HOST,dbPort:e.MAGIKA_DB_PORT,dbName:e.MAGIKA_DB_NAME,dbUser:e.MAGIKA_DB_USER,tlsMode:e.MAGIKA_DB_TLS_MODE})
assert.ok(e.MAGIKA_DB_PASSWORD,'Credencial ausente')
assert.ok(e.MAGIKA_DB_CA_FILE,'CA confiavel do projeto obrigatoria')
const client=new Client({host:destino.dbHost,port:destino.dbPort,database:destino.dbName,user:destino.dbUser,password:e.MAGIKA_DB_PASSWORD,ssl:{ca:readFileSync(e.MAGIKA_DB_CA_FILE,'utf8'),rejectUnauthorized:true,servername:destino.dbHost},connectionTimeoutMillis:10000,statement_timeout:15000,options:'-c default_transaction_read_only=on'})
const r=await consultarIdentidade(client,{compararCatalogo:true})
 console.log(JSON.stringify({destino,identidade:r,autorizado:false,catalogoComparado:true,privilegiosComparados:true}))
}
if(process.argv[1] && import.meta.url===pathToFileURL(process.argv[1]).href) await main()
