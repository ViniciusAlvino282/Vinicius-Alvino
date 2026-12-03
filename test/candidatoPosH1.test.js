import test from 'node:test'
import assert from 'node:assert/strict'
import {gerarCandidatoPosH1} from '../database/admin/etapa15/gerar-candidato-pos-h1.mjs'
import {avaliarPortoes} from '../database/admin/etapa15/avaliar-portoes-pos-h1.mjs'

test('candidato deterministico preserva bloqueio antes de qualquer mutacao e transacao unica',()=>{
 const candidato=gerarCandidatoPosH1()
 assert.deepEqual(gerarCandidatoPosH1(),candidato)
 assert.match(candidato.sql,/^BEGIN;\nDO \$\$ BEGIN RAISE EXCEPTION 'PACOTE OPERACIONAL BLOQUEADO/)
 assert.equal(candidato.sql.match(/^BEGIN;$/gm).length,1)
 assert.equal(candidato.sql.match(/^COMMIT;$/gm).length,1)
 assert.equal(candidato.manifesto.base.migrations.length,43)
 assert.notEqual(candidato.manifesto.sha256,candidato.manifesto.base.sha256)
})

test('evidencia de outro candidato fica pendente e declaracoes nunca liberam SQL',()=>{
 const {sha256}=gerarCandidatoPosH1().manifesto
 const portoes=Object.fromEntries(avaliarPortoes().evidencias.map(({portao})=>[
  portao,{status:'APROVADO',referencia:'fixture-local'}
 ]))
 assert.ok(avaliarPortoes({sha256:'anterior',portoes}).evidencias.every(x=>x.status==='PENDENTE'))
 const resultado=avaliarPortoes({sha256,portoes})
 assert.ok(resultado.evidencias.every(x=>x.status==='DECLARADO'))
 assert.equal(resultado.parecer,'NO-GO')
})
