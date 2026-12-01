// Grafo conservador por nome de rotina; não resolve tipos de argumentos de chamadas.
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
