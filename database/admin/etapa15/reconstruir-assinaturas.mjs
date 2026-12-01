// Reconstrução lexical conservadora. Não substitui o parser do PostgreSQL.
const aliases = new Map(Object.entries({
 timestamptz:'timestamp with time zone',timestamp:'timestamp without time zone',
 int:'integer',int4:'integer',int8:'bigint',int2:'smallint',bool:'boolean',
 varchar:'character varying',float8:'double precision',float4:'real'
}))
const tipos = new Set(['uuid','text','integer','bigint','smallint','boolean','json','jsonb','numeric','decimal','real','double precision','character varying','character','date','timestamp with time zone','timestamp without time zone','time with time zone','time without time zone','interval','bytea','oid','record','name','regclass','regprocedure','void','trigger'])
export function normalizarTipo(valor,{tiposCompostos=[]}={}) {
 let tipo=valor.trim().toLowerCase().replace(/\s+/g,' ').replace(/\s*\.\s*/g,'.')
 let arrays=''
 while(/\[\s*\]$/.test(tipo)){arrays+='[]';tipo=tipo.replace(/\[\s*\]$/,'').trim()}
 tipo=tipo.replace(/^pg_catalog\./,'')
 tipo=aliases.get(tipo)||tipo
 if(tipos.has(tipo))return tipo+arrays
 const conhecidos=[...new Set(tiposCompostos)]
 if(conhecidos.includes(tipo))return tipo+arrays
 const candidatos=conhecidos.filter(t=>t.split('.').pop()===tipo)
 if(candidatos.length===1)return candidatos[0]+arrays
 throw new Error('Tipo não resolvido: '+valor)
}
// Delimitadores e strings simples, incluindo aspas SQL duplicadas.
// Sintaxes não suportadas devem ser rejeitadas em vez de adivinhadas.
export function separarArgumentos(s){
 if(!s.trim())return []
 const partes=[];let inicio=0,n=0,aspas=false
 for(let i=0;i<s.length;i++){
  const c=s[i]
  if(c==="'" ){if(aspas&&s[i+1]==="'"){i++;continue}aspas=!aspas;continue}
  if(aspas)continue
  if(c==='('||c==='[')n++
  else if(c===')'||c===']')n--
  else if(c===','&&n===0){partes.push(s.slice(inicio,i).trim());inicio=i+1}
  if(n<0)throw new Error('Argumentos desbalanceados')
 }
 if(n!==0||aspas)throw new Error('Argumentos desbalanceados')
 partes.push(s.slice(inicio).trim())
 if(partes.some(x=>!x))throw new Error('Argumento vazio')
 return partes
}
export function assinatura(nome,args,opcoes={}){
 if(!/^(public|magika_private|integracao_privada)\.[a-z_][a-z_0-9]*$/i.test(nome))throw new Error('Nome não suportado: '+nome)
 const parametros=separarArgumentos(args).map(arg=>{
  // DEFAULT/igual somente depois de uma declaração simples de tipo.
  const m=/^((?:(?:in|out|inout|variadic)\s+)?(?:[a-z_][\w.]*\s+)?[a-z_][\w.]*(?:\s+(?:with|without)\s+time\s+zone|\s+varying|\s+precision)?(?:\s*\[\s*\])*)(?:\s+(?:default)\s+|\s*=\s*)([\s\S]+)$/i.exec(arg)
  let decl=(m?m[1]:arg).trim(),padrao=m?m[2]:null
  const modo=/^(inout|out|in|variadic)\s+/i.exec(decl)
  if(modo)decl=decl.slice(modo[0].length)
  let tipo,nomeParametro=null
  try{tipo=normalizarTipo(decl,opcoes)}catch(erro){
   const p=/^([a-z_]\w*)\s+(.+)$/i.exec(decl)
   if(!p)throw erro
   nomeParametro=p[1].toLowerCase();tipo=normalizarTipo(p[2],opcoes)
  }
  return {nome:nomeParametro,tipo,modo:modo?modo[1].toLowerCase():'in',padrao}
 })
 return {id:nome.toLowerCase()+'('+parametros.filter(p=>p.modo!=='out').map(p=>p.tipo).join(',')+')',parametros}
}
export function reconstruirAssinaturas(base,eventos,opcoes={}){
 const atual=new Map(),historico=[],pendencias=[]
 for(const r of base){
  const nome=r.nspname+'.'+r.proname
  const a=assinatura(nome,r.args,opcoes)
  if(atual.has(a.id))throw new Error('Assinatura duplicada na base: '+a.id)
  atual.set(a.id,{...r,...a})
 }
 const inicial=new Map(atual)
 for(const e of eventos){
  try{
   const a=assinatura(e.nome,e.args,opcoes),anterior=atual.get(a.id)
   let acao=e.operacao
   if(acao==='criar'||acao==='criar_ou_redefinir'){
    if(acao==='criar'&&anterior)throw new Error('CREATE duplicado: '+a.id)
    const [nspname,proname]=e.nome.toLowerCase().split('.')
    atual.set(a.id,{...a,nspname,proname,args:e.args,definition:e.definition})
    acao=anterior?'redefinida':'nova'
   }else if(acao==='renomear'){
    if(!anterior)throw new Error('Origem ausente: '+a.id)
    const nome=e.nome.split('.')[0]+'.'+e.novoNome
    const b=assinatura(nome,anterior.args,opcoes)
    if(atual.has(b.id))throw new Error('Destino existente: '+b.id)
    atual.delete(a.id)
    atual.set(b.id,{...anterior,...b,proname:e.novoNome.toLowerCase()})
   }else if(acao==='remover'){
    if(!anterior&&!e.ifExists)throw new Error('DROP ausente: '+a.id)
    atual.delete(a.id)
   }else if(acao==='alterar'){
    if(!anterior)throw new Error('ALTER ausente: '+a.id)
   }else throw new Error('Operação não suportada: '+acao)
   historico.push({...e,id:a.id,acao})
  }catch(erro){pendencias.push({...e,motivo:erro.message})}
 }
 const novas=[...atual.keys()].filter(k=>!inicial.has(k)).sort()
 const removidas=[...inicial.keys()].filter(k=>!atual.has(k)).sort()
 const redefinidas=[...atual.keys()].filter(k=>inicial.has(k)&&atual.get(k).definition!==inicial.get(k).definition).sort()
 return {rotinas:[...atual.values()],historico,pendencias,comparacao:{novas,removidas,redefinidas},completo:pendencias.length===0}
}
