import test from 'node:test'
import assert from 'node:assert/strict'
import {generateKeyPairSync,sign,createHash} from 'node:crypto'
import {coletarDrenagem} from '../database/admin/etapa15/coletar-drenagem-suplementar.mjs'
import {gerarManifestoSuplementar,mensagemEvidencia,hashEvidencia} from '../database/admin/etapa15/avaliar-portoes-suplementares.mjs'
import {avaliarPacoteSuplementar,mensagemTriagem,hashRegistroTriagem} from '../database/admin/etapa15/avaliar-pacote-suplementar-v2.mjs'
const a=generateKeyPairSync('ed25519'),b=generateKeyPairSync('ed25519')
const now=Date.parse('2026-12-03T18:00:00Z'),iso=t=>new Date(t).toISOString()
const assinar=(msg,key)=>sign(null,Buffer.from(msg),key).toString('base64')
async function fixture(){
 const rows=['criacao','inclusao','remocao','notificacao'].map(fila=>({fila,leasesVigentes:0,leasesExpirados:0,emTransito:0,indeterminadas:0,pendentesSemTriagem:0,falhasSemTriagem:0}))
 const coleta=await coletarDrenagem({async query(q){
  if(q.startsWith('BEGIN')||q==='ROLLBACK')return {rows:[]}
  if(q.includes('transaction_read_only'))return {rows:[{leitura:'on',isolamento:'repeatable read',instante:iso(now-1000)}]}
  if(q.includes('UNION ALL'))return {rows}
  if(q.includes('cron.job'))return {rows:[{ativos:0}]}
  if(q.includes('desconhecidas'))return {rows:[{desconhecidas:0}]}
  throw Error('SQL inesperado')
 }})
 const consumidores=[{id:'p1',tipo:'produtor'},{id:'c1',tipo:'consumidor'}]
 const contexto={backend:'a'.repeat(40),frontend:'b'.repeat(40),candidato:'c'.repeat(64),inventario:hashEvidencia(consumidores),snapshot:hashEvidencia(coleta),destino:'fixture',janela:'j1'}
 const manifesto=gerarManifestoSuplementar(contexto)
 const bytes=Buffer.from('evidencia sintetica'),artefato=createHash('sha256').update(bytes).digest('hex'),artefatos=new Map([[artefato,bytes]])
 const politica={consumidores,revisores:{a:a.publicKey,b:b.publicKey},pessoas:{a:'pessoa-a',b:'pessoa-b'},revisoresPorTipo:{suspensao:['b'],portao:['b']},executores:{},autoresTriagem:['a'],revisoresTriagem:['b']}
 const criar=(tipo,sujeito)=>{politica.executores[tipo+':'+sujeito]='a';const e={...contexto,tipo,sujeito,estado:'APROVADO',emitidaEm:iso(now-800),expiraEm:iso(now+10000),artefato,revisor:'b'};e.assinatura=assinar(mensagemEvidencia(e),b.privateKey);return e}
 const evidencias=[...['p1','c1','cron'].map(x=>criar('suspensao',x)),...manifesto.portoes.map(x=>criar('portao',x))]
 const registroJanelas={j1:{...contexto,estado:'ABERTA',inicio:iso(now-60000),fim:iso(now+60000)}}
 const r={versao:1,janela:'j1',destino:'fixture',snapshot:contexto.snapshot,fila:'notificacao',operacaoRef:'e'.repeat(64),decisao:'OBSOLESCENCIA_COMPROVADA',motivoCodigo:'fixture',artefato,autor:'a',revisor:'b',instante:iso(now-500),anterior:'0'.repeat(64)}
 r.assinaturaAutor=assinar(mensagemTriagem(r),a.privateKey);r.assinaturaRevisor=assinar(mensagemTriagem(r),b.privateKey)
 return {contexto,coleta,manifesto,politica,evidencias,artefatos,registroJanelas,triagem:[r],checkpointTriagem:{quantidade:1,cabeca:hashRegistroTriagem(r)},now}
}
test('fluxo coletor manifesto evidencias triagem portoes integrado, sem autorizar',async()=>{
 const r=avaliarPacoteSuplementar(await fixture());assert.deepEqual(r,{autorizado:false,resultado:'AGUARDANDO_AUTORIZACAO_INDEPENDENTE',bloqueios:[]})
})
for(const [nome,mutar,motivo] of [
 ['artefato ausente',f=>f.artefatos.clear(),'artefato_invalido'],
 ['bytes adulterados',f=>f.artefatos.set(f.evidencias[0].artefato,Buffer.from('outro')),'artefato_invalido'],
 ['artefato não binário',f=>f.artefatos.set(f.evidencias[0].artefato,'texto'),'artefato_invalido'],
 ['executor revisa própria evidência',f=>f.politica.executores['suspensao:p1']='b','segregacao_revisor'],
 ['mesma pessoa',f=>f.politica.pessoas.a='pessoa-b','identidades_nao_unicas'],
 ['mesma chave',f=>f.politica.revisores.a=b.publicKey,'identidades_nao_unicas'],
 ['executor não identificado',f=>delete f.politica.executores['suspensao:p1'],'segregacao_revisor'],
 ['janela encerrada',f=>f.registroJanelas.j1.estado='ENCERRADA','janela_nao_vigente'],
 ['janela ausente',f=>delete f.registroJanelas.j1,'janela_nao_vigente'],
 ['janela expirada',f=>f.registroJanelas.j1.fim=iso(now),'janela_nao_vigente'],
 ['coleta anterior à janela',f=>f.registroJanelas.j1.inicio=iso(now-500),'janela_nao_vigente'],
 ['evidência fora da janela',f=>f.registroJanelas.j1.fim=iso(now+5000),'evidencia_fora_janela'],
 ['evidência anterior ao snapshot',f=>{const e=f.evidencias[0];e.emitidaEm=iso(now-2000);e.assinatura=assinar(mensagemEvidencia(e),b.privateKey)},'evidencia_fora_janela'],
 ['triagem anterior ao snapshot',f=>{const r=f.triagem[0];r.instante=iso(now-2000);r.assinaturaAutor=assinar(mensagemTriagem(r),a.privateKey);r.assinaturaRevisor=assinar(mensagemTriagem(r),b.privateKey);f.checkpointTriagem.cabeca=hashRegistroTriagem(r)},'triagem_fora_janela'],
 ['triagem adulterada',f=>f.triagem[0].decisao='QUARENTENA','registro_triagem_invalido'],
 ['triagem truncada',f=>f.triagem=[],'checkpoint_divergente'],
 ['checkpoint ausente',f=>delete f.checkpointTriagem,'checkpoint_invalido'],
 ['assinatura de triagem adulterada',f=>f.triagem[0].assinaturaAutor='AAAA','registro_triagem_invalido'],
 ['triagem duplicada',f=>f.triagem.push(f.triagem[0]),'registro_triagem_invalido'],
 ['indeterminada não é zerada pela triagem',f=>f.coleta.evidencia.filas.inclusao.indeterminadas=1,'drenagem:inclusao:indeterminadas']
])test(nome+' bloqueia',async()=>{const f=await fixture();mutar(f);const r=avaliarPacoteSuplementar(f);assert.equal(r.autorizado,false);assert.equal(r.resultado,'BLOQUEADO');assert.ok(r.bloqueios.includes(motivo),JSON.stringify(r))})
