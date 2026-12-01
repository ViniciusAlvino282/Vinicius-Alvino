import test from 'node:test'
import assert from 'node:assert/strict'
import {grafoRotinas,componentesCiclicos} from '../database/admin/etapa15/grafo-rotinas.mjs'
const rotina=(nome,corpo,args='')=>({nspname:'public',proname:nome,args,definition:'CREATE FUNCTION public.'+nome+'('+args+') RETURNS void AS $body$ '+corpo+' $body$ LANGUAGE plpgsql'})
const e=(origem,destino)=>({origem,destino})
test('grafo acíclico não produz componentes',()=>assert.deepEqual(componentesCiclicos([e('a','b'),e('b','c')]),[]))
test('detecta ciclo de três rotinas e autorreferência',()=>assert.deepEqual(componentesCiclicos([e('a','b'),e('b','c'),e('c','a'),e('d','d'),e('c','d')]),[['a','b','c'],['d']]))
test('separa componentes independentes e ignora arestas repetidas',()=>assert.deepEqual(componentesCiclicos([e('a','b'),e('b','a'),e('a','b'),e('c','d'),e('d','c'),e('b','c')]),[['a','b'],['c','d']]))
test('classifica relação e conserva chamada de rotina',()=>{
 const r=grafoRotinas([rotina('a','INSERT INTO public.t(id) VALUES (1); PERFORM public.b();'),rotina('b','SELECT 1')],{relacoes:['public.t']})
 assert.deepEqual(r.arestas,[e('public.a()','public.b()')])
 assert.deepEqual(r.referenciasRelacoes,[{origem:'public.a()',nome:'public.t'}])
 assert.deepEqual(r.ambiguidades,[])
})
test('preserva ambiguidades de sobrecarga e nomes compartilhados',()=>{
 const r=grafoRotinas([rotina('a','SELECT public.b(1), public.c(1), public.d()'),rotina('b','SELECT 1','x integer'),rotina('b','SELECT 1','x text'),rotina('c','SELECT 1','x integer')],{relacoes:['public.c']})
 assert.deepEqual(r.ambiguidades.map(x=>x.motivo),['sobrecarga','relacao_e_rotina','nao_resolvida'])
 assert.deepEqual(r.arestas,[])
})
test('rejeita assinatura repetida',()=>assert.throws(()=>grafoRotinas([rotina('a','SELECT 1'),rotina('a','SELECT 2')]),/Assinatura duplicada/))
test('sinaliza corpo não extraído',()=>assert.equal(grafoRotinas([{nspname:'public',proname:'a',args:'',definition:'SELECT 1'}]).ambiguidades[0].motivo,'corpo_nao_extraido'))

const candidata=(nome,corpo,args='')=>({...rotina(nome,corpo,args),parametros:[]})
test('resolve aridades diferentes e evita falso ciclo no wrapper',()=>{
 const r=grafoRotinas([candidata('a','SELECT public.b(1), public.b(1,2)'),candidata('b','SELECT public.b(x,2)','x integer'),candidata('b','SELECT 1','x integer, y integer')])
 assert.equal(r.ambiguidades.length,0)
 assert.equal(r.resolvidasPorAridade.length,2)
 assert.equal(r.arestas.length,3)
 assert.deepEqual(componentesCiclicos(r.arestas),[])
})
test('defaults sobrepostos preservam ambiguidade',()=>{
 const r=grafoRotinas([candidata('a','SELECT public.b(1)'),candidata('b','SELECT 1','x integer'),candidata('b','SELECT 1','x integer, y integer DEFAULT 2')])
 assert.equal(r.ambiguidades.length,1)
 assert.equal(r.arestas.length,0)
})
test('conta chamadas aninhadas e literais com virgulas',()=>{
 const r=grafoRotinas([candidata('a',"SELECT public.b(concat('a,b','c'), array[1,2])"),candidata('b','SELECT 1','x text'),candidata('b','SELECT 1','x text, y integer[]')])
 assert.equal(r.ambiguidades.length,0)
 assert.deepEqual(r.resolvidasPorAridade[0].aridades,[2])
})
test('argumentos nomeados permanecem ambiguos',()=>{
 const r=grafoRotinas([candidata('a','SELECT public.b(x => 1)'),candidata('b','SELECT 1','x integer'),candidata('b','SELECT 1','x integer, y integer')])
 assert.equal(r.ambiguidades.length,1)
 assert.equal(r.arestas.length,0)
})
test('variadic e defaults desconhecidos impedem resolucao',()=>{
 const a=candidata('a','SELECT public.b(1)')
 for(const b of [candidata('b','SELECT 1','VARIADIC x integer[]'),rotina('b','SELECT 1','x integer, y integer')]){
  const r=grafoRotinas([a,candidata('b','SELECT 1','x integer'),b])
  assert.equal(r.ambiguidades.length,1)
  assert.equal(r.arestas.length,0)
 }
})
test('chamadas de mesma aridade com tipos diferentes permanecem ambiguas',()=>{
 const r=grafoRotinas([candidata('a','SELECT public.b(1)'),candidata('b','SELECT 1','x integer'),candidata('b','SELECT 1','x text')])
 assert.equal(r.ambiguidades.length,1)
 assert.equal(r.arestas.length,0)
})
