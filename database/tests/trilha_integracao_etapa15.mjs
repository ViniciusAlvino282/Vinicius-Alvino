import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'

const inventario=JSON.parse(readFileSync(new URL('../admin/etapa15/comparacao.json',import.meta.url),'utf8'))
export const migrationsIntegracao=inventario.local
 .filter(x=>x.version>='20261126129000'&&x.version<='20261128010500')
 .sort((a,b)=>a.version.localeCompare(b.version)).map(x=>x.path)
assert.equal(migrationsIntegracao.length,25)
assert.equal(new Set(migrationsIntegracao).size,25)
export const isolamentoCrm='database/admin/etapa15/proposta-isolamento-crm-integracao.sql'
export const isolamentoConsultas='database/admin/etapa15/proposta-isolamento-consultas-crm.sql'
