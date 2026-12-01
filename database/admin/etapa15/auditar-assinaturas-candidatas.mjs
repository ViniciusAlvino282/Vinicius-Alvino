import assert from 'node:assert/strict'
import {readFileSync,writeFileSync} from 'node:fs'
import {extrairEventos} from './extrair-eventos-rotinas.mjs'
import {reconstruirAssinaturas} from './reconstruir-assinaturas.mjs'
import {grafoRotinas,componentesCiclicos} from './grafo-rotinas.mjs'
const root=new URL('../../../',import.meta.url)
const catalogo=new URL('../catalogo-crm-20261201/',import.meta.url)
const json=url=>JSON.parse(readFileSync(url,'utf8'))
const base=Array.from({length:12},(_,i)=>json(new URL('functions-'+String(i+1).padStart(2,'0')+'.json',catalogo))).flat()
const relacoes=json(new URL('relations.json',catalogo))
const inventario=json(new URL('comparacao.json',import.meta.url))
const migrations=inventario.local.filter(x=>x.version>='20261120120000'&&x.version<='20261128010500').sort((a,b)=>a.version.localeCompare(b.version))
assert.equal(base.length,91)
assert.equal(relacoes.length,37)
assert.equal(migrations.length,36)
assert.equal(new Set(migrations.map(m=>m.version)).size,36)
const eventos=[],pendencias=[]
const nomesRelacoes=new Set(relacoes.map(r=>r.nspname+'.'+r.relname))
for(const m of migrations){
 const sql=readFileSync(new URL(m.path,root),'utf8')
 const e=extrairEventos(sql,m.version)
 eventos.push(...e.eventos);pendencias.push(...e.pendencias)
 // Indicadores lexicais; nomes de relações novas não são prova de existência.
 for(const match of sql.matchAll(/\bcreate\s+table\s+(?:if\s+not\s+exists\s+)?((?:public|magika_private|integracao_privada)\.[a-z_][a-z_0-9]*)/gi))nomesRelacoes.add(match[1].toLowerCase())
}
const resultado=reconstruirAssinaturas(base,eventos,{tiposCompostos:[...nomesRelacoes]})
const gBase=grafoRotinas(base,{relacoes})
const gCandidato=grafoRotinas(resultado.rotinas,{relacoes:[...nomesRelacoes]})
const resumoGrafo=g=>({arestas:g.arestas.length,referenciasRelacoes:g.referenciasRelacoes.length,ambiguidades:g.ambiguidades,resolvidasPorAridade:g.resolvidasPorAridade,ciclos:componentesCiclicos(g.arestas)})
const relatorio={
 escopo:'Reconstrução lexical, não homologação PostgreSQL; SQL dinâmico e resolução de search_path não garantidos.',
 migrations:migrations.map(m=>m.version),base:base.length,candidato:resultado.rotinas.length,
 eventos:resultado.historico.map(({definition,...e})=>e),
 pendenciasExtracao:pendencias,
 pendenciasReconstrucao:resultado.pendencias.map(({definition,...e})=>e),
 comparacao:resultado.comparacao,grafoBase:resumoGrafo(gBase),grafoCandidato:resumoGrafo(gCandidato),
 completoLexical:pendencias.length===0&&resultado.completo
}
const saida=JSON.stringify(relatorio,null,2)+'\n'
if(process.argv[2])writeFileSync(process.argv[2],saida)
else process.stdout.write(saida)
if(!relatorio.completoLexical)process.exitCode=1
