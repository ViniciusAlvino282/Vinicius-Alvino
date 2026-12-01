// Indicadores lexicais de DDL. Não é parser PostgreSQL.
export function inventariarDDL(sql) {
 const eventos=[]
 const re=/\b(create\s+or\s+replace|create|alter|drop)\s+(function|procedure|table|view)\s+(?:if\s+(?:not\s+)?exists\s+)?((?:public|magika_private|integracao_privada)\.[a-z_][a-z_0-9]*)/gi
 for(const m of sql.matchAll(re)){
  const verbo=m[1].toLowerCase().replace(/\s+/g,' ')
  eventos.push({operacao:({'create or replace':'criar_ou_redefinir',create:'criar',alter:'alterar',drop:'remover'})[verbo],tipo:m[2].toLowerCase(),objeto:m[3].toLowerCase(),linha:sql.slice(0,m.index).split('\n').length})
 }
 const dinamico=[]
 for(const m of sql.matchAll(/\bexecute\s+(?!function\b|procedure\b)(?:format\s*\(|quote_ident\s*\(|quote_literal\s*\(|[a-z_]\w*\s*(?=;|using\b|into\b|\|\|))/gi))
  dinamico.push({linha:sql.slice(0,m.index).split('\n').length,trecho:m[0]})
 return {eventos,dinamico}
}
