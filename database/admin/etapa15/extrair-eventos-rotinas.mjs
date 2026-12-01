// Extrator lexical para o subconjunto de DDL usado pelas migrations candidatas.
// Ignora comentários, literais e corpos dollar-quoted ao localizar comandos.
function tokens(sql){
 const re=/--[^\n]*|\/\*[\s\S]*?\*\/|'(?:''|[^'])*'|"(?: ""|[^"])*"|\$[a-zA-Z_][\w]*\$|\$\$|[a-zA-Z_][\w$]*|[^\s]/g
 const out=[];let m
 while((m=re.exec(sql))){
  const t=m[0]
  if(t.startsWith('--')||t.startsWith('/*'))continue
  if(/^\$(?:[a-zA-Z_]\w*)?\$$/.test(t)){
   const fim=sql.indexOf(t,re.lastIndex)
   if(fim<0)throw new Error('Corpo dollar-quoted não encerrado')
   out.push({t:'$corpo$',inicio:m.index,fim:fim+t.length})
   re.lastIndex=fim+t.length;continue
  }
  out.push({t:t.toLowerCase(),inicio:m.index,fim:re.lastIndex})
 }
 return out
}
export function extrairEventos(sql,version){
 const ts=tokens(sql),eventos=[],pendencias=[]
 for(let i=0;i<ts.length;i++){
  const inicio=i,verbo=ts[i].t
  if(!['create','alter','drop'].includes(verbo))continue
  let j=i+1,operacao=verbo==='create'?'criar':verbo==='alter'?'alterar':'remover'
  if(verbo==='create'&&ts[j]?.t==='or'&&ts[j+1]?.t==='replace'){operacao='criar_ou_redefinir';j+=2}
  if(ts[j]?.t!=='function')continue
  j++;let ifExists=false
  if(ts[j]?.t==='if'&&ts[j+1]?.t==='exists'){ifExists=true;j+=2}
  const nome=ts[j]?.t+'.'+ts[j+2]?.t
  const linha=sql.slice(0,ts[inicio].inicio).split('\n').length
  if(ts[j+1]?.t!=='.'||! /^(public|magika_private|integracao_privada)\.[a-z_]\w*$/.test(nome)||ts[j+3]?.t!=='('){
   pendencias.push({version,linha,motivo:'Cabeçalho FUNCTION não suportado'});continue
  }
  const abertura=j+3;let n=1;j=abertura+1
  for(;j<ts.length&&n;j++){if(ts[j].t==='(')n++;else if(ts[j].t===')')n--}
  if(n){pendencias.push({version,linha,motivo:'Argumentos não encerrados'});continue}
  const args=sql.slice(ts[abertura].fim,ts[j-1].inicio)
  let fim=j;while(fim<ts.length&&ts[fim].t!==';')fim++
  if(fim===ts.length){pendencias.push({version,linha,motivo:'Comando sem terminador'});continue}
  const definition=sql.slice(ts[inicio].inicio,ts[fim].fim)
  const e={version,linha,operacao,nome,args,ifExists}
  if(verbo==='alter'&&ts[j]?.t==='rename'&&ts[j+1]?.t==='to'){
   e.operacao='renomear';e.novoNome=ts[j+2]?.t
  }else if(verbo==='alter'&&ts[j]?.t==='set'&&ts[j+1]?.t==='schema'){
   pendencias.push({version,linha,motivo:'SET SCHEMA não suportado'});i=fim;continue
  }
  if(verbo==='drop'&&ts.slice(j,fim).some(x=>x.t===','||x.t==='cascade')){
   pendencias.push({version,linha,motivo:'DROP múltiplo ou CASCADE exige análise'});i=fim;continue
  }
  if(verbo==='create')e.definition=definition
  eventos.push(e);i=fim
 }
 return {eventos,pendencias}
}
