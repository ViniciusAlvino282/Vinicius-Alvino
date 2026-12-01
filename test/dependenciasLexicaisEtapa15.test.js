import test from 'node:test'
import assert from 'node:assert/strict'
import {classificarDependencias,resumirDependencias} from '../database/admin/etapa15/dependencias-lexicais.mjs'
const m=(version,declarations,references)=>({version,declarations,references})
test('classifica base, anterior, mesma, posterior e não localizada',()=>{
 const r=classificarDependencias([m('02',['public.b'],['public.a','public.b','public.c','public.d','public.x']),m('01',['public.a'],[]),m('03',['public.c'],[])],new Set(['public.x']))
 assert.deepEqual(Object.fromEntries(r[0].edges.map(e=>[e.name,e.classificacao])),{'public.a':'anterior','public.b':'mesma','public.c':'posterior','public.d':'nao_localizada','public.x':'base'})
 assert.deepEqual(resumirDependencias(r).contagem,{base:1,anterior:1,mesma:1,posterior:1,nao_localizada:1})
})
test('base tem precedência sem ocultar redefinições',()=>{
 const r=classificarDependencias([m('02',[],['public.a']),m('01',['public.a'],[]),m('03',['public.a'],[])],new Set(['public.a']))
 assert.equal(r[0].edges[0].classificacao,'base')
 assert.deepEqual(r[0].edges[0].anteriores,['01'])
 assert.deepEqual(r[0].edges[0].futuras,['03'])
})
test('deduplica referências e declarações e ordena versões',()=>{
 const r=classificarDependencias([m('03',['public.a'],[]),m('01',['public.a','public.a'],[]),m('02',[],['public.a','public.a'])],new Set())
 assert.equal(r[2].edges.length,1)
 assert.deepEqual(r[2].edges[0].versions,['01','03'])
})
test('referências posteriores e ausentes entram na investigação',()=>{
 const r=classificarDependencias([m('01',['public.a'],['public.b','public.z']),m('02',['public.b'],['public.a'])],new Set())
 assert.deepEqual(resumirDependencias(r).investigar.map(x=>x.classificacao),['posterior','nao_localizada'])
})
