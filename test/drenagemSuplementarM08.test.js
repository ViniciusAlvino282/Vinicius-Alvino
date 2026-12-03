import test from 'node:test'
import assert from 'node:assert/strict'
import { avaliarDrenagem } from '../database/admin/etapa15/avaliar-drenagem-suplementar.mjs'
const filas=['criacao','inclusao','remocao','notificacao']
const campos=['leasesVigentes','leasesExpirados','emTransito','indeterminadas','pendentesSemTriagem','falhasSemTriagem']
const fixture=()=>({produtoresSuspensos:true,consumidoresSuspensos:true,cronSuspenso:true,snapshotConsistente:true,filas:Object.fromEntries(filas.map(f=>[f,Object.fromEntries(campos.map(c=>[c,0]))]))})
function bloqueia(e,c){const r=avaliarDrenagem(e);assert.equal(r.autorizado,false);assert.equal(r.resultado,'BLOQUEADO');assert.ok(r.bloqueios.includes(c))}
test('drenagem compatível nunca autoriza aplicação',()=>assert.deepEqual(avaliarDrenagem(fixture()),{autorizado:false,resultado:'DRENAGEM_COMPATIVEL',bloqueios:[]}))
test('evidência ausente bloqueia',()=>bloqueia(undefined,'criacao:ausente'))
for(const [campo,motivo] of Object.entries({produtoresSuspensos:'produtores_nao_confirmados',consumidoresSuspensos:'consumidores_nao_confirmados',cronSuspenso:'cron_nao_confirmado',snapshotConsistente:'snapshot_nao_confirmado'})){
 test('exige confirmação '+campo,()=>{const e=fixture();delete e[campo];bloqueia(e,motivo)})
}
for(const f of filas){
 test('exige fila '+f,()=>{const e=fixture();delete e.filas[f];bloqueia(e,f+':ausente')})
 for(const c of campos){
  test('bloqueia evidência não zerada ou inválida '+f+':'+c,()=>{
   for(const v of [1,-1,undefined,null,'0',NaN,0.5]){const e=fixture();e.filas[f][c]=v;bloqueia(e,f+':'+c)}
  })
 }
}
