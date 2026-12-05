import assert from 'node:assert/strict'
import {validarDestinoDeclarado} from './validar-destino-implantacao.mjs'
const ref='zdxrznerbxxdxdhlhmle'
const base={projectRef:ref,apiUrl:'https://'+ref+'.supabase.co/',dbHost:'db.'+ref+'.supabase.co',dbPort:5432,dbName:'postgres',dbUser:'postgres',tlsMode:'verify-full'}
const resultado=validarDestinoDeclarado(base)
assert.deepEqual(resultado,{projectRef:ref,dbHost:base.dbHost,dbPort:5432,dbName:'postgres',dbUser:'postgres',tlsMode:'verify-full',autorizado:false})
console.log('OK destino valido sem autorizacao DDL')
const casos=[
 ['projectRef','outro','Projeto divergente'],
 ['apiUrl','https://outro.supabase.co/','URL API divergente'],
 ['apiUrl','http://'+ref+'.supabase.co/','URL API divergente'],
 ['apiUrl',base.apiUrl+'rest/v1','URL API divergente'],
 ['apiUrl',base.apiUrl+'?x=1','URL API divergente'],
 ['apiUrl','https://usuario:senha@'+ref+'.supabase.co/','URL API divergente'],
 ['apiUrl','not-a-url',/Invalid URL/],
 ['dbHost','db.outro.supabase.co','Host direto divergente'],
 ['dbHost','pooler.supabase.com','Host direto divergente'],
 ['dbHost',base.dbHost+'.example.com','Host direto divergente'],
 ['dbPort',6543,'Porta divergente'],
 ['dbName','outro','Banco divergente'],
 ['dbUser','service_role','Usuario divergente'],
 ['tlsMode','require','TLS com verificacao'],
 ['tlsMode','disable','TLS com verificacao']
]
for(const [campo,valor,erro] of casos){
 assert.throws(()=>validarDestinoDeclarado({...base,[campo]:valor}),erro instanceof RegExp?erro:new RegExp(erro))
}
for(const campo of Object.keys(base)){
 const copia={...base};delete copia[campo]
 assert.throws(()=>validarDestinoDeclarado(copia))
}
console.log('OK '+casos.length+' destinos invalidos e '+Object.keys(base).length+' campos ausentes bloqueados')

const pooler={...base,dbHost:'aws-1-us-west-2.pooler.supabase.com',dbUser:'postgres.'+ref}
assert.deepEqual(validarDestinoDeclarado(pooler),{...resultado,dbHost:pooler.dbHost,dbUser:pooler.dbUser})
for(const invalido of [{dbUser:'postgres'},{dbUser:'postgres.outro'},{dbPort:6543},{dbHost:'aws-2-us-west-2.pooler.supabase.com'},
 {dbHost:pooler.dbHost+'.example.com'},{tlsMode:'require'}])assert.throws(()=>validarDestinoDeclarado({...pooler,...invalido}))
assert.throws(()=>validarDestinoDeclarado({...base,dbUser:pooler.dbUser}),/Usuario divergente/)
console.log('OK Session Pooler exato e destinos alternativos bloqueados')
