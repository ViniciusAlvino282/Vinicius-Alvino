import {assinatura,separarArgumentos} from './reconstruir-assinaturas.mjs'
// Só resolve sobrecargas com argumentos posicionais e aridade inequívoca.
export function aridadeChamada(corpo,abertura){
 let pilha=['('],aspas=false
 for(let i=abertura+1;i<corpo.length;i++){
  const c=corpo[i]
  if(c==="'"){if(aspas&&corpo[i+1]==="'"){i++;continue}aspas=!aspas;continue}
  if(aspas)continue
  if(c==='
export function grafoRotinas(rotinas, {relacoes=[]}={}) {
 const nomesRelacoes=new Set(relacoes.map(r=>typeof r==='string'?r:r.nspname+'.'+r.relname))
 const referenciasRelacoes=[]
 const porNome=new Map()
 const porId=new Map()
 const resolvidasPorAridade=[]
 const ids=new Set()
 for(const r of rotinas){
  const nome=r.nspname+'.'+r.proname
  const id=nome+'('+r.args+')'
  if(ids.has(id))throw new Error('Assinatura duplicada: '+id)
  ids.add(id)
  porId.set(id,r)
  if(!porNome.has(nome))porNome.set(nome,[])
  porNome.get(nome).push(id)
 }
 const arestas=[]
 const ambiguidades=[]
 for(const r of rotinas){
  const origem=r.nspname+'.'+r.proname+'('+r.args+')'
  // Extrai somente o corpo delimitado por AS $tag$; exclui cabeçalho CREATE.
  const m=/\bAS\s+(\$[a-z_0-9]*\$)([\s\S]*?)\1/i.exec(r.definition)
  if(!m){ambiguidades.push({origem,motivo:'corpo_nao_extraido'});continue}
  const chamadas=[...m[2].matchAll(/\b((?:public|magika_private|integracao_privada)\.[a-z_][a-z_0-9]*)\s*\(/gi)]
  const nomes=new Set(chamadas.map(x=>x[1].toLowerCase()))
  for(const nome of nomes){
   const destinos=porNome.get(nome)||[]
   if(nomesRelacoes.has(nome)&&destinos.length===0){referenciasRelacoes.push({origem,nome});continue}
   if(nomesRelacoes.has(nome)&&destinos.length){ambiguidades.push({origem,nome,candidatos:destinos,motivo:'relacao_e_rotina'});continue}
   if(destinos.length===1)arestas.push({origem,destino:destinos[0]})
   else if(destinos.length>1){
    const faixas=destinos.map(id=>({id,faixa:faixa(porId.get(id),[...nomesRelacoes])}))
    const aridades=chamadas.filter(x=>x[1].toLowerCase()===nome).map(x=>aridadeChamada(m[2],x.index+x[0].length-1))
    const alvos=aridades.map(n=>n===null||faixas.some(f=>!f.faixa)?[]:faixas.filter(f=>n>=f.faixa.min&&n<=f.faixa.max).map(f=>f.id))
    for(const destino of new Set(alvos.filter(a=>a.length===1).map(a=>a[0])))arestas.push({origem,destino})
    if(alvos.every(a=>a.length===1))resolvidasPorAridade.push({origem,nome,aridades,destinos:[...new Set(alvos.flat())]})
    else ambiguidades.push({origem,nome,candidatos:destinos,motivo:'sobrecarga'})
   }else ambiguidades.push({origem,nome,candidatos:destinos,motivo:'nao_resolvida'})
  }
 }
 return {arestas,ambiguidades,referenciasRelacoes,resolvidasPorAridade}
}
export function componentesCiclicos(arestas) {
 const adj=new Map()
 for(const {origem,destino} of arestas){
  if(!adj.has(origem))adj.set(origem,new Set())
  if(!adj.has(destino))adj.set(destino,new Set())
  adj.get(origem).add(destino)
 }
 const index=new Map(), low=new Map(), pilha=[], ativo=new Set(), grupos=[]
 let contador=0
 function visitar(v){
  index.set(v,contador);low.set(v,contador++);pilha.push(v);ativo.add(v)
  for(const w of adj.get(v)){
   if(!index.has(w)){visitar(w);low.set(v,Math.min(low.get(v),low.get(w)))}
   else if(ativo.has(w))low.set(v,Math.min(low.get(v),index.get(w)))
  }
  if(low.get(v)===index.get(v)){
   const grupo=[];let w
   do{w=pilha.pop();ativo.delete(w);grupo.push(w)}while(w!==v)
   if(grupo.length>1||adj.get(v).has(v))grupos.push(grupo.sort())
  }
 }
 for(const v of adj.keys())if(!index.has(v))visitar(v)
 return grupos.sort((a,b)=>a[0].localeCompare(b[0]))
}
||c==='"'||c==='\\'||corpo.startsWith('--',i)||corpo.startsWith('/*',i))return null
  if(c==='('||c==='[')pilha.push(c)
  else if(c===')'||c===']'){
   if(pilha.pop()!==(c===')'?'(':'['))return null
   if(!pilha.length){
    const args=corpo.slice(abertura+1,i)
    if(/=>|:=|\bvariadic\b/i.test(args))return null
    try{return separarArgumentos(args).length}catch{return null}
   }
  }
 }
 return null
}
function faixa(r,relacoes){
 try{
  const ps=assinatura(r.nspname+'.'+r.proname,r.args,{tiposCompostos:relacoes}).parametros.filter(p=>p.modo!=='out')
  if(ps.some(p=>p.modo==='variadic'))return null
  // Catálogo oficial usa argumentos de identidade, sem defaults. Sem definição
  // correspondente não podemos inferir aridade mínima para uma sobrecarga.
  if(!r.parametros)return null
  const min=ps.filter(p=>p.padrao===null).length
  return {min,max:ps.length}
 }catch{return null}
}
// Grafo conservador por nome e aridade; não resolve tipos de argumentos.
export function grafoRotinas(rotinas, {relacoes=[]}={}) {
 const nomesRelacoes=new Set(relacoes.map(r=>typeof r==='string'?r:r.nspname+'.'+r.relname))
 const referenciasRelacoes=[]
 const porNome=new Map()
 const ids=new Set()
 for(const r of rotinas){
  const nome=r.nspname+'.'+r.proname
  const id=nome+'('+r.args+')'
  if(ids.has(id))throw new Error('Assinatura duplicada: '+id)
  ids.add(id)
  if(!porNome.has(nome))porNome.set(nome,[])
  porNome.get(nome).push(id)
 }
 const arestas=[]
 const ambiguidades=[]
 for(const r of rotinas){
  const origem=r.nspname+'.'+r.proname+'('+r.args+')'
  // Extrai somente o corpo delimitado por AS $tag$; exclui cabeçalho CREATE.
  const m=/\bAS\s+(\$[a-z_0-9]*\$)([\s\S]*?)\1/i.exec(r.definition)
  if(!m){ambiguidades.push({origem,motivo:'corpo_nao_extraido'});continue}
  const nomes=new Set([...m[2].matchAll(/\b((?:public|magika_private|integracao_privada)\.[a-z_][a-z_0-9]*)\s*\(/gi)].map(x=>x[1].toLowerCase()))
  for(const nome of nomes){
   const destinos=porNome.get(nome)||[]
   if(nomesRelacoes.has(nome)&&destinos.length===0){referenciasRelacoes.push({origem,nome});continue}
   if(nomesRelacoes.has(nome)&&destinos.length){ambiguidades.push({origem,nome,candidatos:destinos,motivo:'relacao_e_rotina'});continue}
   if(destinos.length===1)arestas.push({origem,destino:destinos[0]})
   else ambiguidades.push({origem,nome,candidatos:destinos,motivo:destinos.length?'sobrecarga':'nao_resolvida'})
  }
 }
 return {arestas,ambiguidades,referenciasRelacoes}
}
export function componentesCiclicos(arestas) {
 const adj=new Map()
 for(const {origem,destino} of arestas){
  if(!adj.has(origem))adj.set(origem,new Set())
  if(!adj.has(destino))adj.set(destino,new Set())
  adj.get(origem).add(destino)
 }
 const index=new Map(), low=new Map(), pilha=[], ativo=new Set(), grupos=[]
 let contador=0
 function visitar(v){
  index.set(v,contador);low.set(v,contador++);pilha.push(v);ativo.add(v)
  for(const w of adj.get(v)){
   if(!index.has(w)){visitar(w);low.set(v,Math.min(low.get(v),low.get(w)))}
   else if(ativo.has(w))low.set(v,Math.min(low.get(v),index.get(w)))
  }
  if(low.get(v)===index.get(v)){
   const grupo=[];let w
   do{w=pilha.pop();ativo.delete(w);grupo.push(w)}while(w!==v)
   if(grupo.length>1||adj.get(v).has(v))grupos.push(grupo.sort())
  }
 }
 for(const v of adj.keys())if(!index.has(v))visitar(v)
 return grupos.sort((a,b)=>a[0].localeCompare(b[0]))
}
