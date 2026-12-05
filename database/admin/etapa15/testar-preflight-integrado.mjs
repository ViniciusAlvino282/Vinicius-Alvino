// Integração dos comparadores e ciclo de conexão; sem rede/credenciais.
import assert from 'node:assert/strict'
import {readFileSync} from 'node:fs'
import {fileURLToPath} from 'node:url'
import {hostSessionPooler,validarDestinoDeclarado} from './validar-destino-implantacao.mjs'
import {codigoSaidaPreflight,configurarConexaoPreflight,consultarIdentidade,main} from './verificar-servidor-implantacao.mjs'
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

const ref='zdxrznerbxxdxdhlhmle'
const caFile=fileURLToPath(import.meta.url)
const env={MAGIKA_PROJECT_REF:ref,MAGIKA_API_URL:'https://'+ref+'.supabase.co/',MAGIKA_DB_HOST:hostSessionPooler,
 MAGIKA_DB_PORT:'5432',MAGIKA_DB_NAME:'postgres',MAGIKA_DB_USER:'postgres.'+ref,MAGIKA_DB_TLS_MODE:'verify-full',
 MAGIKA_DB_CA_FILE:caFile,MAGIKA_DB_PASSWORD:'senha-sintetica'}
const declarado={projectRef:ref,apiUrl:env.MAGIKA_API_URL,dbHost:hostSessionPooler,dbPort:5432,dbName:'postgres',
 dbUser:env.MAGIKA_DB_USER,tlsMode:'verify-full'}
const destino=validarDestinoDeclarado(declarado)
const config=configurarConexaoPreflight(destino,env,{coleta:true})
assert.equal(config.host,hostSessionPooler)
assert.equal(config.user,'postgres.'+ref)
assert.deepEqual(config.ssl,{ca:readFileSync(caFile,'utf8'),rejectUnauthorized:true,servername:hostSessionPooler})
assert.equal(config.query_timeout,20000)
assert.equal(config.options,undefined)
assert.equal(config.statement_timeout,undefined)
await assert.rejects(()=>main({...env,MAGIKA_DB_PASSWORD:undefined},{m08:true}),error=>error.message.includes('Informe o invent'))
await assert.rejects(()=>main({...env,MAGIKA_DB_PASSWORD:undefined},{m08:true,coleta:true}),/Credencial ausente/)
assert.throws(()=>configurarConexaoPreflight(destino,env),/Session Pooler exige coleta ou referencia/)
assert.equal(configurarConexaoPreflight(destino,env,{referenciaOperacional:true}).ssl.servername,hostSessionPooler)
const direto=validarDestinoDeclarado({...declarado,dbHost:'db.'+ref+'.supabase.co',dbUser:'postgres'})
assert.equal(configurarConexaoPreflight(direto,env).options,'-c default_transaction_read_only=on')
assert.equal(codigoSaidaPreflight({coleta:true,resultado:'AGUARDANDO_REVISAO_INDEPENDENTE'}),2)
assert.equal(codigoSaidaPreflight({coleta:false,resultado:'COMPATIVEL_COM_REFERENCIA'}),0)
assert.equal(codigoSaidaPreflight({coleta:false,resultado:'DIVERGENTE'}),1)
assert.throws(()=>codigoSaidaPreflight({coleta:true,resultado:'BLOQUEADO'}),/Coleta nao concluida/)
console.log('OK TLS verify-full, coleta exclusiva e opções do Session Pooler')
