// Inventário lexical: não resolve SQL dinâmico, assinaturas ou colunas.
export function classificarDependencias(all, base) {
 const origins = new Map()
 for (const item of all) for (const name of item.declarations) {
  if (!origins.has(name)) origins.set(name,new Set())
  origins.get(name).add(item.version)
 }
 return all.map(item=>({...item,edges:[...new Set(item.references)].sort().map(name=>{
  const versions=[...(origins.get(name)||[])].sort()
  const anteriores=versions.filter(v=>v<item.version)
  const futuras=versions.filter(v=>v>item.version)
  const naBase=base.has(name), naMesmaMigration=versions.includes(item.version)
  return {name,versions,naBase,anteriores,naMesmaMigration,futuras,
   classificacao:naBase?'base':anteriores.length?'anterior':naMesmaMigration?'mesma':futuras.length?'posterior':'nao_localizada'}
 })}))
}
export function resumirDependencias(report) {
 const contagem={base:0,anterior:0,mesma:0,posterior:0,nao_localizada:0}
 const investigar=[]
 for(const item of report) for(const edge of item.edges) {
  contagem[edge.classificacao]++
  if(['posterior','nao_localizada'].includes(edge.classificacao)) investigar.push({version:item.version,...edge})
 }
 return {migrations:report.length,contagem,investigar}
}
