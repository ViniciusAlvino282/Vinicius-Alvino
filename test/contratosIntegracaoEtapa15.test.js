import test from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { verificarContratosIntegracao, auditarPapeisIntegracao } from '../database/tests/contratos_integracao_etapa15.mjs'

const contratos=JSON.parse(readFileSync(new URL('../database/admin/etapa15/contratos-integracao.json',import.meta.url),'utf8'))
const escalar='autorizar_executor_integracao'
const tabular='reivindicar_inclusao_integracao'
function catalogo(alvo, alterar=rows=>rows){
 const chamadas=[]
 return {chamadas, async query(sql,[nome]){
  assert.match(sql,/pg_proc/)
  assert.match(sql,/p\.proargtypes\[i\]/)
  chamadas.push(nome)
  const c=contratos.find(x=>x.nome===nome)
  assert.ok(c)
  const row={argumentos:c.entrada.map(e=>e.nome),tipos_entrada:c.entrada.map(e=>e.tipo),
   valores_padrao:c.entrada.filter(e=>e.opcional).map(e=>e.padrao).join(', ')||null,
   obrigatorios:c.entrada.filter(e=>!e.opcional).length,conjunto:c.retorno==='table',
   retorno:c.retorno==='table'?'TABLE('+c.colunas.join(',')+')':c.retorno,
   colunas:c.colunas||[],tipos_colunas:c.tipos_colunas||[],permitido:true,indevido:false}
  return {rows:nome===alvo?alterar([row]):[row]}
 }}
}
test('31 contratos validos e consultados uma vez',async()=>{
 const c=catalogo();await verificarContratosIntegracao(c)
 assert.deepEqual(c.chamadas,contratos.map(x=>x.nome))
 assert.equal(contratos.reduce((n,c)=>n+c.entrada.length,0),118)
 assert.equal(contratos.reduce((n,c)=>n+c.entrada.filter(e=>e.opcional).length,0),13)
})
const editar=fn=>rows=>{fn(rows[0]);return rows}
for(const [nome,alvo,alterar,erro] of [
 ['RPC ausente',escalar,()=>[],/ausente ou ambiguo/],
 ['sobrecarga compativel',escalar,rows=>[...rows,{...rows[0]}],/ausente ou ambiguo/],
 ['sobrecarga incompativel',escalar,rows=>[...rows,{...rows[0],argumentos:['p_outro']}],/Sobrecarga inesperada/],
 ['tipo de entrada',escalar,editar(r=>r.tipos_entrada[0]='text'),/Tipos de entrada/],
 ['ordem de entrada',escalar,editar(r=>r.argumentos.reverse()),/Ordem e nomes/],
 ['nome de entrada',escalar,editar(r=>r.argumentos[0]='p_outro'),/ausente ou ambiguo/],
 ['opcional removido',tabular,editar(r=>{r.argumentos.pop();r.tipos_entrada.pop()}),/Ordem e nomes/],
 ['opcional adicionado',tabular,editar(r=>{r.argumentos.push('p_extra');r.tipos_entrada.push('text')}),/Ordem e nomes/],
 ['obrigatorio virou opcional',escalar,editar(r=>r.obrigatorios--),/Obrigatoriedade/],
 ['opcional virou obrigatorio',tabular,editar(r=>r.obrigatorios++),/ausente ou ambiguo/],
 ['default alterado',tabular,editar(r=>r.valores_padrao='999'),/Valores padrao/],
 ['default ausente',tabular,editar(r=>r.valores_padrao=null),/Valores padrao/],
 ['default inesperado',escalar,editar(r=>r.valores_padrao='1'),/Valores padrao/],
 ['retorno escalar',escalar,editar(r=>r.retorno='text'),/Tipo de retorno/],
 ['escalar virou conjunto',escalar,editar(r=>r.conjunto=true),/Retorno conjunto/],
 ['tabela virou escalar',tabular,editar(r=>r.conjunto=false),/Retorno nao tabular/],
 ['coluna renomeada',tabular,editar(r=>{r.colunas=[...r.colunas];r.colunas[0]='outro'}),/Colunas de retorno/],
 ['tipo de coluna',tabular,editar(r=>{r.tipos_colunas=[...r.tipos_colunas];r.tipos_colunas[0]='text'}),/Tipos das colunas/],
 ['sem EXECUTE tecnico',escalar,editar(r=>r.permitido=false),/Sem EXECUTE/],
 ['EXECUTE indevido',escalar,editar(r=>r.indevido=true),/EXECUTE indevido/]
]){
 test('rejeita '+nome,async()=>{await assert.rejects(verificarContratosIntegracao(catalogo(alvo,alterar)),erro)})
}
const papeis=()=>['magika_integracao','magika_integracao_api'].map(rolname=>({rolname,rolcanlogin:false,rolinherit:false,rolsuper:false,rolbypassrls:false,rolcreaterole:false,rolcreatedb:false,rolreplication:false}))
const acesso=()=>({privado:false,criar:false,heranca:false,tabelas:false})
function clientePapeis(roles=papeis(),acl=acesso()){
 return {async query(sql){return {rows:sql.includes('FROM pg_roles WHERE')?roles:[acl]}}}
}
test('papeis restritos validos',async()=>auditarPapeisIntegracao(clientePapeis()))
for(const atributo of ['rolcanlogin','rolinherit','rolsuper','rolbypassrls','rolcreaterole','rolcreatedb','rolreplication']){
 test('rejeita papel com '+atributo,async()=>{const r=papeis();r[0][atributo]=true;await assert.rejects(auditarPapeisIntegracao(clientePapeis(r)),/Papel privilegiado/)})
}
for(const atributo of ['privado','criar','heranca','tabelas']){
 test('rejeita acesso '+atributo,async()=>{const acl=acesso();acl[atributo]=true;await assert.rejects(auditarPapeisIntegracao(clientePapeis(papeis(),acl)),{code:'ERR_ASSERTION'})})
}
test('rejeita papel ausente',async()=>assert.rejects(auditarPapeisIntegracao(clientePapeis(papeis().slice(0,1))),{code:'ERR_ASSERTION'}))
