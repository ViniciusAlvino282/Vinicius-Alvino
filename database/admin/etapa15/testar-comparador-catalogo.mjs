// Testes determinísticos do comparador, sem rede nem credenciais.
import assert from 'node:assert/strict'
import {catalogo,criterios,comparar} from './comparar-catalogo.mjs'
const tipos=Object.keys(criterios)
assert.equal(tipos.length,9)
assert.equal(Object.values(catalogo).reduce((n,v)=>n+v.length,0),788)
function cliente(alterar=()=>{}){
 const dados=structuredClone(catalogo)
 alterar(dados)
 const consultados=[]
 return {consultados,async query(sql){
  const tipo=tipos.find(t=>criterios[t][0]===sql)
  assert.ok(tipo,'Consulta inesperada')
  consultados.push(tipo)
  return {rows:structuredClone(dados[tipo])}
 }}
}
const original=cliente()
await comparar(original)
assert.deepEqual(original.consultados,tipos)
const casos=[
 ['schema ausente',d=>d.schemas.pop()],
 ['relacao extra',d=>d.relations.push({...d.relations[0],relname:'magika_objeto_extra'})],
 ['coluna alterada',d=>d.columns[0].attnotnull=!d.columns[0].attnotnull],
 ['constraint alterada',d=>d.constraints[0].definition+=' /* divergencia */'],
 ['indice alterado',d=>d.indexes[0].indexdef+=' /* divergencia */'],
 ['trigger alterado',d=>d.triggers[0].tgenabled='D'],
 ['funcao alterada',d=>d.functions[0].definition+='\n-- divergencia'],
 ['proprietario alterado',d=>d.functions[0].owner='outro'],
 ['ACL alterada',d=>d.functions[0].acl=d.functions[0].acl===null?'{postgres=X/postgres}':null],
 ['default ACL ausente',d=>d.defaults.pop()],
 ['politica inesperada',d=>d.policies.push({schemaname:'public',tablename:'alunos',policyname:'politica_inesperada'})]
]
for(const [nome,alterar] of casos){
 await assert.rejects(()=>comparar(cliente(alterar)),/Catálogo reconstruído diverge da extração/,nome)
 console.log('OK rejeicao: '+nome)
}
console.log('OK 1 referencia valida e '+casos.length+' divergencias rejeitadas')
