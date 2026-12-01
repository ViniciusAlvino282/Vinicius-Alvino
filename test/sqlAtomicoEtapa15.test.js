import test from 'node:test'
import assert from 'node:assert/strict'
import { sqlAtomico } from '../database/tests/sql_atomico_etapa15.mjs'

test('envolve SQL sem transacao',()=>{
 assert.equal(sqlAtomico('SELECT 1;'),'BEGIN;\nSELECT 1;\nCOMMIT;\n')
})
test('preserva uma unica transacao',()=>{
 assert.equal(sqlAtomico('BEGIN;\nSELECT 1;\nCOMMIT;'),'BEGIN;\n\nSELECT 1;\n\nCOMMIT;\n')
})
test('preserva comentario inicial antes de BEGIN',()=>{
 assert.equal(sqlAtomico('-- fixture\nBEGIN;\nSELECT 1;\nCOMMIT;'),'BEGIN;\n-- fixture\n\nSELECT 1;\n\nCOMMIT;\n')
})
test('aceita bloco de comentario aninhado',()=>{
 const r=sqlAtomico('/* A /* B */ C */\nBEGIN; SELECT 1; COMMIT;')
 assert.equal((r.match(/\bBEGIN;/g)||[]).length,1)
 assert.equal((r.match(/\bCOMMIT;/g)||[]).length,1)
 assert.match(r,/\/\* A \/\* B \*\/ C \*\//)
})
test('injeta falha antes do commit externo',()=>{
 assert.match(sqlAtomico('-- fixture\nBEGIN; SELECT 1; COMMIT;',true),/SELECT 1\/0;\nCOMMIT;\n$/)
})
test('rejeita BEGIN sem COMMIT',()=>assert.throws(()=>sqlAtomico('-- fixture\nBEGIN; SELECT 1;'),/Limites transacionais/))
test('rejeita COMMIT sem BEGIN',()=>assert.throws(()=>sqlAtomico('SELECT 1; COMMIT;'),/Limites transacionais/))
test('rejeita comentario inicial incompleto',()=>assert.throws(()=>sqlAtomico('/* sem fechamento'),/Comentario SQL nao encerrado/))
