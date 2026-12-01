import test from 'node:test'
import assert from 'node:assert/strict'
import {assinatura,normalizarTipo,separarArgumentos,reconstruirAssinaturas} from '../database/admin/etapa15/reconstruir-assinaturas.mjs'
import {extrairEventos} from '../database/admin/etapa15/extrair-eventos-rotinas.mjs'
const base=[{nspname:'public',proname:'f',args:'p_id uuid',definition:'original'}]
const evento=(operacao,args='uuid',extras={})=>({operacao,nome:'public.f',args,...extras})
test('normaliza aliases e tipos compostos',()=>{
 assert.equal(normalizarTipo('timestamptz'),'timestamp with time zone')
 assert.equal(normalizarTipo('int4[]'),'integer[]')
 assert.equal(normalizarTipo('alunos',{tiposCompostos:['public.alunos']}),'public.alunos')
 assert.throws(()=>normalizarTipo('alunos',{tiposCompostos:['public.alunos','integracao_privada.alunos']}),/não resolvido/)
})
test('nomes, defaults e parâmetros de saída não integram identidade',()=>{
 const r=assinatura('public.f',"IN p_id uuid, p_data timestamptz DEFAULT now(), OUT resultado text")
 assert.equal(r.id,'public.f(uuid,timestamp with time zone)')
 assert.equal(r.parametros[1].padrao,'now()')
 assert.equal(r.parametros[2].modo,'out')
})
test('separa argumentos com funções e vírgulas em literais',()=>{
 assert.deepEqual(separarArgumentos("p text DEFAULT concat('a,b', 'c'), q integer"),["p text DEFAULT concat('a,b', 'c')",'q integer'])
 assert.throws(()=>separarArgumentos('a uuid, b text DEFAULT (1'),/desbalanceados/)
})
test('preserva sobrecargas e redefine somente a assinatura alvo',()=>{
 const r=reconstruirAssinaturas(base,[evento('criar','text',{definition:'texto'}),evento('criar_ou_redefinir','p uuid',{definition:'nova definição'})])
 assert.equal(r.completo,true)
 assert.deepEqual(r.comparacao.novas,['public.f(text)'])
 assert.deepEqual(r.comparacao.redefinidas,['public.f(uuid)'])
 assert.equal(r.rotinas.length,2)
})
test('renomeação seguida de recriação conserva legado',()=>{
 const r=reconstruirAssinaturas(base,[evento('renomear','uuid',{novoNome:'f_legado'}),evento('criar','p uuid',{definition:'nova'})])
 assert.equal(r.completo,true)
 assert.deepEqual(r.comparacao.novas,['public.f_legado(uuid)'])
 assert.equal(r.rotinas.find(x=>x.proname==='f_legado').definition,'original')
})
test('drop remove apenas a sobrecarga indicada',()=>{
 const r=reconstruirAssinaturas(base,[evento('criar','text',{definition:'texto'}),evento('remover','uuid')])
 assert.deepEqual(r.comparacao.removidas,['public.f(uuid)'])
 assert.equal(r.rotinas[0].id,'public.f(text)')
})
test('inconsistências impedem conclusão lexical',()=>{
 const r=reconstruirAssinaturas(base,[evento('criar'),evento('alterar','integer'),evento('remover','text'),evento('criar','tipo_inexistente')])
 assert.equal(r.completo,false)
 assert.equal(r.pendencias.length,4)
 assert.equal(r.rotinas.length,1)
})
test('extrator preserva ordem e ignora DDL em comentário e corpo',()=>{
 const sql="-- DROP FUNCTION public.f(uuid);\nCREATE FUNCTION public.f(p uuid DEFAULT gen_random_uuid()) RETURNS uuid AS $$ BEGIN RAISE NOTICE 'ALTER FUNCTION public.f(uuid);'; RETURN p; END $$ LANGUAGE plpgsql;\nALTER FUNCTION public.f(uuid) RENAME TO f_legado;\nDROP FUNCTION IF EXISTS public.f(text);"
 const r=extrairEventos(sql,'01')
 assert.equal(r.pendencias.length,0)
 assert.deepEqual(r.eventos.map(x=>x.operacao),['criar','renomear','remover'])
 assert.equal(r.eventos[0].args,'p uuid DEFAULT gen_random_uuid()')
 assert.equal(r.eventos[1].novoNome,'f_legado')
 assert.equal(r.eventos[2].ifExists,true)
})
test('extrator sinaliza SET SCHEMA e DROP CASCADE',()=>{
 const r=extrairEventos('ALTER FUNCTION public.f(uuid) SET SCHEMA outro; DROP FUNCTION public.f(uuid) CASCADE;','01')
 assert.equal(r.eventos.length,0)
 assert.equal(r.pendencias.length,2)
})
test('extrator e reconstrutor preservam sequência completa',()=>{
 const sql='ALTER FUNCTION public.f(uuid) RENAME TO f_legado; CREATE FUNCTION public.f(p uuid) RETURNS uuid AS $$ SELECT p $$ LANGUAGE sql;'
 const e=extrairEventos(sql,'02')
 const r=reconstruirAssinaturas(base,e.eventos)
 assert.equal(e.pendencias.length,0)
 assert.equal(r.completo,true)
 assert.deepEqual(r.rotinas.map(x=>x.id).sort(),['public.f(uuid)','public.f_legado(uuid)'])
})
