import assert from 'node:assert/strict'

// Identifica apenas o prefixo de comentários SQL/whitespace.
// Não reinterpreta strings, corpos PL/pgSQL ou comandos internos.
function prefixoTrivia(sql) {
 let i=0
 while(i<sql.length) {
  if(/\s/.test(sql[i])) {i++;continue}
  if(sql.startsWith('--',i)) {
   const fim=sql.indexOf('\n',i+2)
   i=fim<0?sql.length:fim+1
   continue
  }
  if(sql.startsWith('/*',i)) {
   let nivel=1
   i+=2
   while(i<sql.length && nivel) {
    if(sql.startsWith('/*',i)){nivel++;i+=2}
    else if(sql.startsWith('*/',i)){nivel--;i+=2}
    else i++
   }
   assert.equal(nivel,0,'Comentario SQL nao encerrado')
   continue
  }
  break
 }
 return i
}
export function sqlAtomico(sql,falha=false) {
 assert.equal(typeof sql,'string')
 const i=prefixoTrivia(sql)
 const prefixo=sql.slice(0,i)
 const resto=sql.slice(i)
 const inicio=/^begin\s*;/i.test(resto)
 const fim=/\bcommit\s*;\s*$/i.test(resto)
 assert.equal(inicio,fim,'Limites transacionais inesperados')
 const corpo=inicio?prefixo+resto.replace(/^begin\s*;/i,'').replace(/\bcommit\s*;\s*$/i,''):sql
 return 'BEGIN;\n'+corpo+'\n'+(falha?'SELECT 1/0;\n':'')+'COMMIT;\n'
}
