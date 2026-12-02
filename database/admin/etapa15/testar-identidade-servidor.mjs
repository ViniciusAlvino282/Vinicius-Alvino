import assert from 'node:assert/strict'
import {validarIdentidade,consultarIdentidade} from './verificar-servidor-implantacao.mjs'
const base={banco:'postgres',papel:'postgres',sessao:'postgres',rolsuper:false,rolcreaterole:true,rolcreatedb:true,rolbypassrls:true,leitura:'on',tls:true,versao:170011}
assert.doesNotThrow(()=>validarIdentidade(base))
const casos={banco:'outro',papel:'service_role',sessao:'outro',rolsuper:true,rolcreaterole:false,rolcreatedb:false,rolbypassrls:false,leitura:'off',tls:false,versao:160000}
for(const [campo,valor] of Object.entries(casos)){
 assert.throws(()=>validarIdentidade({...base,[campo]:valor}),{name:'AssertionError'})
}
assert.throws(()=>validarIdentidade({...base,versao:180000}))
for(const campo of Object.keys(base)){
 const copia={...base};delete copia[campo]
 assert.throws(()=>validarIdentidade(copia))
}
function cliente({identidade=base,falha}={}){
 const eventos=[]
 return {eventos,async connect(){eventos.push('connect');if(falha==='connect')throw Error('falha connect')},
 async query(sql){eventos.push(sql);if(sql.startsWith('SELECT')){if(falha==='query')throw Error('falha query');return {rows:[identidade]}}return {rows:[]}},
 async end(){eventos.push('end')}}
}
const ok=cliente()
assert.deepEqual(await consultarIdentidade(ok),base)
assert.equal(ok.eventos[0],'connect')
assert.equal(ok.eventos[1],'BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY')
assert.equal(ok.eventos[2].startsWith('SELECT'),true)
assert.deepEqual(ok.eventos.slice(-2),['ROLLBACK','end'])
for(const c of [cliente({falha:'connect'}),cliente({falha:'query'}),cliente({identidade:{...base,tls:false}})]){
 await assert.rejects(()=>consultarIdentidade(c))
 assert.equal(c.eventos.at(-1),'end')
}
console.log('OK identidade valida, 11 alteracoes invalidas, 10 campos ausentes e 4 ciclos de conexao simulados')
