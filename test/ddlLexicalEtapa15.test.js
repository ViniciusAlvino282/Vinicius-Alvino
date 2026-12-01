import test from 'node:test'
import assert from 'node:assert/strict'
import {inventariarDDL} from '../database/admin/etapa15/ddl-lexical.mjs'
test('distingue criação, redefinição, alteração e remoção',()=>{
 const r=inventariarDDL('create function public.a();\nCREATE OR REPLACE FUNCTION public.a();\nalter table public.b add column c text;\ndrop function public.a();')
 assert.deepEqual(r.eventos.map(x=>x.operacao),['criar','criar_ou_redefinir','alterar','remover'])
 assert.deepEqual(r.eventos.map(x=>x.linha),[1,2,3,4])
})
test('identifica execute format sem confundir execute function de trigger',()=>{
 const r=inventariarDDL("execute format('alter table public.%I',nome);\ncreate trigger t execute function public.a();")
 assert.equal(r.dinamico.length,1)
 assert.equal(r.dinamico[0].linha,1)
})
test('reconhece IF EXISTS e IF NOT EXISTS',()=>{
 const r=inventariarDDL('CREATE TABLE IF NOT EXISTS public.a(); DROP TABLE IF EXISTS public.b;')
 assert.deepEqual(r.eventos.map(x=>x.objeto),['public.a','public.b'])
})
