// Validador offline de destino declarado. Nao autentica o servidor nem autoriza DDL.
import assert from 'node:assert/strict'
import {pathToFileURL} from 'node:url'
const projeto='zdxrznerbxxdxdhlhmle'
export const hostSessionPooler='aws-1-us-west-2.pooler.supabase.com'
export function validarDestinoDeclarado({projectRef,apiUrl,dbHost,dbPort,dbName,dbUser,tlsMode}){
 assert.equal(projectRef,projeto,'Projeto divergente')
 const api=new URL(apiUrl)
 assert.equal(api.href,'https://'+projeto+'.supabase.co/','URL API divergente')
 const pooler=dbHost===hostSessionPooler
 assert.ok(dbHost==='db.'+projeto+'.supabase.co'||pooler,'Host direto divergente ou Session Pooler nao autorizado')
 assert.equal(String(dbPort),'5432','Porta divergente')
 assert.equal(dbName,'postgres','Banco divergente')
 assert.equal(dbUser,pooler?'postgres.'+projeto:'postgres','Usuario divergente')
 assert.equal(tlsMode,'verify-full','TLS com verificacao de identidade obrigatorio')
 return {projectRef:projeto,dbHost,dbPort:5432,dbName,dbUser,tlsMode,autorizado:false}
}
if(process.argv[1] && import.meta.url===pathToFileURL(process.argv[1]).href){
 const e=process.env
 console.log(JSON.stringify(validarDestinoDeclarado({projectRef:e.MAGIKA_PROJECT_REF,apiUrl:e.MAGIKA_API_URL,dbHost:e.MAGIKA_DB_HOST,dbPort:e.MAGIKA_DB_PORT,dbName:e.MAGIKA_DB_NAME,dbUser:e.MAGIKA_DB_USER,tlsMode:e.MAGIKA_DB_TLS_MODE})))
}
