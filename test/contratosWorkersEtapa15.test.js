import test from 'node:test'
import assert from 'node:assert/strict'
import {verificarContratosWorkers} from '../database/tests/contratos_workers_etapa15.mjs'
const rows = (resultado='OK') => Array.from({length:9},(_,i)=>({assinatura:'rpc'+i,resultado}))
const cliente = rows => ({query:async sql=>{assert.match(sql,/to_regprocedure/);return {rows}}})
test('aceita nove contratos candidatos compatíveis',async()=>assert.equal((await verificarContratosWorkers(cliente(rows()))).length,9))
test('aceita ausência esperada na base',async()=>assert.equal((await verificarContratosWorkers(cliente(rows('AUSENTE')),{modo:'base'})).length,9))
for(const resultado of ['AUSENTE','ARGUMENTOS_INCOMPATIVEIS','RETORNO_INCOMPATIVEL','ACL_INCOMPATIVEL']){
 test('rejeita '+resultado,async()=>{
  const dados=rows();dados[4].resultado=resultado
  await assert.rejects(verificarContratosWorkers(cliente(dados)),/Contratos incompatíveis/)
 })
}
test('rejeita inventário incompleto ou duplicado',async()=>{
 await assert.rejects(verificarContratosWorkers(cliente(rows().slice(1))),/Inventário incompleto/)
 const dados=rows();dados[8].assinatura=dados[0].assinatura
 await assert.rejects(verificarContratosWorkers(cliente(dados)),/Assinaturas duplicadas/)
})
test('rejeita modo desconhecido',async()=>await assert.rejects(verificarContratosWorkers(cliente(rows()),{modo:'outro'}),/Modo inválido/))
