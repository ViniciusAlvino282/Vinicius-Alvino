import assert from 'node:assert/strict'
import {consultas,referencia,compararPrivilegios} from './comparar-privilegios.mjs'
const tipos=Object.keys(consultas)
function cliente(alterar=()=>{}){
 const dados=structuredClone(referencia);alterar(dados)
 return {async query(sql){const tipo=tipos.find(k=>consultas[k][0]===sql);assert.ok(tipo);return {rows:dados[tipo]}}}
}
assert.deepEqual(await compararPrivilegios(cliente()),{total:2537,divergencias:0})
assert.deepEqual(await compararPrivilegios(cliente(d=>{for(const rows of Object.values(d))rows.reverse();for(const rows of Object.values(d))for(const r of rows)if(Array.isArray(r.direitos))r.direitos.reverse()})),{total:2537,divergencias:0})
const casos=[
 ['concessao relacao',d=>{const r=d.relacoes.find(r=>r.direitos===null);assert.ok(r);r.direitos=['SELECT']}],
 ['revogacao relacao',d=>{const r=d.relacoes.find(r=>r.direitos?.includes('SELECT'));assert.ok(r);r.direitos=r.direitos.filter(x=>x!=='SELECT')}],
 ['concessao coluna',d=>{const r=d.colunas.find(r=>r.direitos===null);assert.ok(r);r.direitos=['UPDATE']}],
 ['revogacao coluna',d=>{const r=d.colunas.find(r=>r.direitos?.length);assert.ok(r);r.direitos=null}],
 ['execute concedido',d=>{d.funcoes.find(r=>!r.permitido).permitido=true}],
 ['execute revogado',d=>{d.funcoes.find(r=>r.permitido).permitido=false}],
 ['schema alterado',d=>{d.schemas[0].direitos=['CREATE','USAGE']}],
 ['admin option',d=>{d.membros[0].admin_option=!d.membros[0].admin_option}],
 ['inherit option',d=>{d.membros[0].inherit_option=!d.membros[0].inherit_option}],
 ['set option',d=>{d.membros[0].set_option=!d.membros[0].set_option}],
 ['grantor',d=>{d.membros[0].origem='origem_inesperada'}],
 ['objeto ausente',d=>d.relacoes.pop()],
 ['objeto extra',d=>d.colunas.push({...d.colunas[0],attname:'coluna_inesperada'})],
 ['associacao extra',d=>d.membros.push({...d.membros[0],papel:'papel_inesperado'})]
]
for(const [nome,alterar] of casos){await assert.rejects(()=>compararPrivilegios(cliente(alterar)),/Privilegios efetivos divergentes/,nome);console.log('OK rejeicao: '+nome)}
await assert.rejects(()=>compararPrivilegios(cliente(d=>d.relacoes.push({...d.relacoes[0]}))),/Chave duplicada/)
await assert.rejects(()=>compararPrivilegios(cliente(d=>{delete d.colunas[0].attname})),/Chave ausente/)
console.log('OK 18 cenarios do comparador de privilegios')
