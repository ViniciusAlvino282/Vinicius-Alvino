import test from 'node:test'
import assert from 'node:assert/strict'
import { coletarDrenagem } from '../database/admin/etapa15/coletar-drenagem-suplementar.mjs'
const filas=['criacao','inclusao','remocao','notificacao']
const rows=()=>filas.map(fila=>({fila,leasesVigentes:0,leasesExpirados:0,emTransito:0,indeterminadas:0,pendentesSemTriagem:0,falhasSemTriagem:0}))
function fake({leitura='on',isolamento='repeatable read',dados=rows(),erro=false,ativos=0,desconhecidas=0}={}){
 const chamadas=[]
 return {chamadas,async query(sql){
  chamadas.push(sql)
  if(sql.startsWith('BEGIN')||sql==='ROLLBACK')return {rows:[]}
  if(sql.includes('transaction_read_only'))return {rows:[{leitura,isolamento,instante:'sintetico'}]}
  if(sql.includes('UNION ALL')){if(erro)throw Error('fixture');return {rows:dados}}
  if(sql.includes('cron.job'))return {rows:[{ativos}]}
  if(sql.includes('desconhecidas'))return {rows:[{desconhecidas}]}
  throw Error('SQL inesperado')
 }}
}
test('coleta em transação somente leitura e fecha com rollback',async()=>{
 const c=fake(),r=await coletarDrenagem(c)
 assert.equal(c.chamadas[0],'BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY')
 assert.equal(c.chamadas.at(-1),'ROLLBACK')
 assert.equal(r.evidencia.snapshotConsistente,true)
 assert.equal(r.resultado,'BLOQUEADO')
 assert.equal(r.autorizado,false)
 assert.deepEqual(Object.keys(r.evidencia.filas),filas)
})
test('zero contagens não prova suspensão externa nem triagem',async()=>{
 const r=await coletarDrenagem(fake())
 assert.equal(r.evidencia.produtoresSuspensos,false)
 assert.equal(r.evidencia.consumidoresSuspensos,false)
 assert.equal(r.evidencia.cronSuspenso,false)
})
test('propaga contagem de pendências e indeterminações',async()=>{
 const dados=rows();dados[1].indeterminadas=3;dados[3].pendentesSemTriagem=9
 const r=await coletarDrenagem(fake({dados}))
 assert.ok(r.bloqueios.includes('inclusao:indeterminadas'))
 assert.ok(r.bloqueios.includes('notificacao:pendentesSemTriagem'))
})
test('informa cron ativo e ações desconhecidas sem liberar',async()=>{
 const r=await coletarDrenagem(fake({ativos:1,desconhecidas:2}))
 assert.equal(r.cronAtivo,1);assert.equal(r.acoesDesconhecidas,2);assert.equal(r.autorizado,false)
})
for(const [nome,opcoes] of [['leitura incorreta',{leitura:'off'}],['isolamento incorreto',{isolamento:'read committed'}],['fila ausente',{dados:rows().slice(1)}],['fila duplicada',{dados:[...rows().slice(0,3),rows()[0]]}],['erro de consulta',{erro:true}]]){
 test(nome+' rejeita e encerra transação',async()=>{
  const c=fake(opcoes);await assert.rejects(coletarDrenagem(c));assert.equal(c.chamadas.at(-1),'ROLLBACK')
 })
}
test('consulta usa somente projeção agregada, sem retornar registros',async()=>{
 const c=fake();await coletarDrenagem(c);const sql=c.chamadas.find(q=>q.includes('UNION ALL'))
 assert.equal((sql.match(/SELECT /g)||[]).length,4)
 assert.ok(sql.includes('count(*) FILTER'))
 assert.ok(!/SELECT\s+\*/i.test(sql))
})
