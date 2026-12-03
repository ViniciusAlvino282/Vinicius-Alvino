import test from 'node:test'
import assert from 'node:assert/strict'
import {generateKeyPairSync,sign} from 'node:crypto'
import {avaliarPortoes,gerarManifestoSuplementar,mensagemEvidencia,hashEvidencia} from '../database/admin/etapa15/avaliar-portoes-suplementares.mjs'
const {privateKey,publicKey}=generateKeyPairSync('ed25519')
const now=Date.parse('2026-12-03T18:00:00Z')
function fixture(){
 const consumidores=[{id:'p1',tipo:'produtor'},{id:'c1',tipo:'consumidor'}]
 const filas=Object.fromEntries(['criacao','inclusao','remocao','notificacao'].map(f=>[f,{leasesVigentes:0,leasesExpirados:0,emTransito:0,indeterminadas:0,pendentesSemTriagem:0,falhasSemTriagem:0}]))
 const coleta={instante:new Date(now-1000).toISOString(),cronAtivo:0,acoesDesconhecidas:0,evidencia:{snapshotConsistente:true,filas}}
 const contexto={backend:'a'.repeat(40),frontend:'b'.repeat(40),candidato:'c'.repeat(64),inventario:hashEvidencia(consumidores),snapshot:hashEvidencia(coleta),destino:'fixture',janela:'janela-fixture'}
 const manifesto=gerarManifestoSuplementar(contexto)
 const politica={consumidores,revisores:{r1:publicKey},revisoresPorTipo:{suspensao:['r1'],portao:['r1']}}
 const criar=(tipo,sujeito)=>{const e={...contexto,tipo,sujeito,estado:'APROVADO',emitidaEm:new Date(now-2000).toISOString(),expiraEm:new Date(now+10000).toISOString(),artefato:'d'.repeat(64),revisor:'r1'};e.assinatura=sign(null,Buffer.from(mensagemEvidencia(e)),privateKey).toString('base64');return e}
 const evidencias=[...['p1','c1','cron'].map(x=>criar('suspensao',x)),...manifesto.portoes.map(x=>criar('portao',x))]
 return {contexto,coleta,manifesto,politica,evidencias,now}
}
function bloqueia(f){const r=avaliarPortoes(f);assert.equal(r.autorizado,false);assert.equal(r.resultado,'BLOQUEADO');assert.ok(r.bloqueios.length)}
test('todos os portões compatíveis não autorizam implantação',()=>assert.deepEqual(avaliarPortoes(fixture()),{autorizado:false,resultado:'AGUARDANDO_AUTORIZACAO_INDEPENDENTE',bloqueios:[]}))
for(const [nome,mutar] of [
 ['evidência ausente',f=>f.evidencias.pop()],
 ['assinatura adulterada',f=>f.evidencias[0].assinatura='AAAA'],
 ['destino divergente',f=>f.contexto.destino='outro'],
 ['janela divergente',f=>f.contexto.janela='outra'],
 ['commit divergente',f=>f.contexto.backend='f'.repeat(40)],
 ['hash candidato divergente',f=>f.contexto.candidato='f'.repeat(64)],
 ['expiração',f=>f.now+=11000],
 ['revisor desconhecido',f=>f.politica.revisores={} ],
 ['revisor sem atribuição',f=>f.politica.revisoresPorTipo.suspensao=[]],
 ['evidência duplicada',f=>f.evidencias.push(f.evidencias[0])],
 ['inventário incompleto',f=>f.politica.consumidores.pop()],
 ['cron ativo',f=>f.coleta.cronAtivo=1],
 ['ação desconhecida',f=>f.coleta.acoesDesconhecidas=1],
 ['snapshot adulterado',f=>f.coleta.evidencia.filas.inclusao.indeterminadas=1],
 ['manifesto autoriza indevidamente',f=>f.manifesto.autorizado=true],
 ['manifesto ausente',f=>delete f.manifesto],
 ['contexto ausente',f=>delete f.contexto]
])test(nome+' bloqueia',()=>{const f=fixture();mutar(f);bloqueia(f)})
