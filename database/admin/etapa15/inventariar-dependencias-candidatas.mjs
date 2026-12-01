import { readFileSync } from 'node:fs'
import { writeFileSync } from 'node:fs'
const root = new URL('../../../',import.meta.url)
const inventory = JSON.parse(readFileSync(new URL('comparacao.json',import.meta.url),'utf8'))
const files = inventory.local.filter(x=>x.version >= '20261120120000' && x.version <= '20261128010500')
const all = files.map(({version,path})=>{
 const sql = readFileSync(new URL(path,root),'utf8')
 const declarations = [...sql.matchAll(/\b(?:create\s+(?:or\s+replace\s+)?(?:function|procedure|table|view)|alter\s+(?:function|table|view))\s+((?:public|magika_private|integracao_privada)\.[a-z_][a-z_0-9]*)/gi)].map(x=>x[1].toLowerCase())
 const references = [...sql.matchAll(/\b(?:public|magika_private|integracao_privada)\.[a-z_][a-z_0-9]*/gi)].map(x=>x[0].toLowerCase())
 return {version,path,declarations:[...new Set(declarations)].sort(),references:[...new Set(references)].sort()}
})
// RENAME TO cria um nome novo na mesma sequência; não confundir com dependência externa.
for (const item of all) {
 const sql=readFileSync(new URL(item.path,root),'utf8')
 for (const m of sql.matchAll(/\balter\s+function\s+((?:public|magika_private|integracao_privada)\.[a-z_][a-z_0-9]*)\s*\([^;]*?\)\s+rename\s+to\s+([a-z_][a-z_0-9]*)/gi)) {
  item.declarations.push(m[1].split('.')[0].toLowerCase()+'.'+m[2].toLowerCase())
 }
 item.declarations=[...new Set(item.declarations)].sort()
}
const origins = new Map()
for (const item of all) for(const name of item.declarations) {
 if(!origins.has(name)) origins.set(name,[])
 origins.get(name).push(item.version)
}
const report = all.map(item=>({...item,edges:item.references.map(name=>({name,versions:origins.get(name)||[]}))}))
const base = new Set()
const fonte = new URL('../catalogo-crm-20261201/',import.meta.url)
for (const r of JSON.parse(readFileSync(new URL('relations.json',fonte),'utf8'))) base.add(r.nspname+'.'+r.relname)
for (let i=1;i<=12;i++) for (const f of JSON.parse(readFileSync(new URL('functions-'+String(i).padStart(2,'0')+'.json',fonte),'utf8'))) base.add(f.nspname+'.'+f.proname)
for (const item of report) for (const edge of item.edges) {
 edge.naBase=base.has(edge.name)
 edge.anteriores=edge.versions.filter(v=>v<item.version)
 edge.naMesmaMigration=edge.versions.includes(item.version)
 edge.futuras=edge.versions.filter(v=>v>item.version)
 edge.classificacao=edge.naBase?'base':edge.anteriores.length?'anterior':edge.naMesmaMigration?'mesma':edge.futuras.length?'posterior':'nao_localizada'
}
const result = {scope:'lexical references, not dependency proof; includes comments and strings, excludes unqualified and dynamic names',migrations:report}
if(process.argv[2]) writeFileSync(process.argv[2],JSON.stringify(result,null,2)+'\n')
else console.log(JSON.stringify(result,null,2))
