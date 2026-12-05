// Integração dos comparadores e ciclo de conexão; sem rede/credenciais.
import assert from 'node:assert/strict'
import {consultarIdentidade} from './verificar-servidor-implantacao.mjs'
import {catalogo,criterios} from './comparar-catalogo.mjs'
import {referencia,consultas} from './comparar-privilegios.mjs'
const identidade={banco:'postgres',papel:'postgres',sessao:'postgres',rolsuper:false,rolcreaterole:true,rolcreatedb:true,rolbypassrls:true,leitura:'on',tls:true,versao:170011}
const comandos=[...Object.values(criterios).map(v=>v[0]),...Object.values(consultas).map(v=>v[0])]
assert.equal(new Set(comandos).size,14)
function cliente(alterar=()=>{}){
 const dados={catalogo:structuredClone(catalogo),privilegios:structuredClone(referencia)}
 alterar(dados)
 const eventos=[]
 let aberta=false,transacao=false
 return {eventos,async connect(){assert.equal(aberta,false);aberta=true;eventos.push('connect')},
 async query(sql){
  assert.ok(aberta)
  eventos.push(sql)
  if(sql==='BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY'){assert.equal(transacao,false);transacao=true;return {rows:[]}}
  assert.ok(transacao,'Consulta fora da transacao')
  if(sql==='ROLLBACK'){transacao=false;return {rows:[]}}
  if(sql.startsWith('SELECT current_database()'))return {rows:[identidade]}
  if(sql.startsWith('WITH fila AS (')){
   assert.doesNotMatch(sql,/\bBEGIN\b|\bROLLBACK\b/)
   return {rows:[{m08:{total:0}}]}
  }
  for(const [k,v] of Object.entries(criterios))if(v[0]===sql)return {rows:dados.catalogo[k]}
  for(const [k,v] of Object.entries(consultas))if(v[0]===sql)return {rows:dados.privilegios[k]}
  throw Error('Consulta inesperada')
 },
 async end(){aberta=false;transacao=false;eventos.push('end')}}
}
const ok=cliente()
assert.deepEqual(await consultarIdentidade(ok,{compararCatalogo:true}),identidade)
assert.deepEqual(ok.eventos.slice(3,-2),comandos)
assert.deepEqual(ok.eventos.slice(-2),['ROLLBACK','end'])
console.log('OK preflight integrado: 788 metadados e 2537 registros de privilegios')
const estrutural=cliente(d=>d.catalogo.relations.pop())
await assert.rejects(()=>consultarIdentidade(estrutural,{compararCatalogo:true}),/Catálogo reconstruído diverge da extração/)
assert.equal(estrutural.eventos.at(-1),'end')
assert.ok(!estrutural.eventos.includes(consultas.relacoes[0]))
const permissao=cliente(d=>{const r=d.privilegios.relacoes.find(r=>r.direitos===null);assert.ok(r);r.direitos=['SELECT']})
await assert.rejects(()=>consultarIdentidade(permissao,{compararCatalogo:true}),/Privilegios efetivos divergentes/)
assert.equal(permissao.eventos.at(-1),'end')
assert.deepEqual(permissao.eventos.slice(3,-1),comandos)
console.log('OK 3 cenarios integrados: referencia valida, divergencia estrutural e divergencia de privilegios')

const m08=cliente()
assert.deepEqual((await consultarIdentidade(m08,{compararCatalogo:true,m08:true})).m08,{total:0})
assert.deepEqual(m08.eventos.slice(-2),['ROLLBACK','end'])
console.log('OK inventário M08 na mesma transação somente leitura')
