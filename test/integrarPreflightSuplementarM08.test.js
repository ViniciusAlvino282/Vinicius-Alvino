import test from 'node:test'
import assert from 'node:assert/strict'
import {createHash} from 'node:crypto'
import {avaliarComPreflight} from '../database/admin/etapa15/integrar-preflight-suplementar.mjs'
function fixture(){const p={destino:{projectRef:'fixture'},autorizado:false,catalogoComparado:true,privilegiosComparados:true,identidade:{tls:true,leitura:'on',preflight:{resultado:'COMPATIVEL_COM_REFERENCIA'}}};return p}
function args(p){const bytes=Buffer.from(JSON.stringify(p));return [{contexto:{destino:'fixture'},evidencias:[{tipo:'portao',sujeito:'preflight',artefato:createHash('sha256').update(bytes).digest('hex')}]},bytes]}
for(const [nome,mutar] of [['TLS ausente',p=>p.identidade.tls=false],['catalogo divergente',p=>p.catalogoComparado=false],['privilegios divergentes',p=>p.privilegiosComparados=false],['coleta sem aceite',p=>p.identidade.preflight.resultado='AGUARDANDO_REVISAO_INDEPENDENTE'],['destino divergente',p=>p.destino.projectRef='outro'],['autorizacao indevida',p=>p.autorizado=true]]){
 test(nome,()=>{const p=fixture();mutar(p);assert.deepEqual(avaliarComPreflight(...args(p)),{autorizado:false,resultado:'BLOQUEADO',bloqueios:['preflight_nao_vinculado']})})
}
test('artefato divergente',()=>{const [a,b]=args(fixture());a.evidencias[0].artefato='0'.repeat(64);assert.ok(avaliarComPreflight(a,b).bloqueios.includes('preflight_nao_vinculado'))})
test('preflight compativel nao substitui demais portoes',()=>{const r=avaliarComPreflight(...args(fixture()));assert.equal(r.autorizado,false);assert.equal(r.resultado,'BLOQUEADO');assert.ok(!r.bloqueios.includes('preflight_nao_vinculado'))})
