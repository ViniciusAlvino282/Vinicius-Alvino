import test from 'node:test'
import assert from 'node:assert/strict'
import {readFile} from 'node:fs/promises'
import {generateKeyPairSync,sign,createHash} from 'node:crypto'
import {abrirJanela,encerrarJanela,avancarCheckpoint,revogarChave,consumirPacote} from '../admin/etapa15/custodia-suplementar-m08.mjs'
import {gerarManifestoSuplementar,mensagemEvidencia,hashEvidencia} from '../admin/etapa15/avaliar-portoes-suplementares.mjs'
import {mensagemTriagem,hashRegistroTriagem} from '../admin/etapa15/avaliar-pacote-suplementar-v2.mjs'
const zero='0'.repeat(64)
test('custodia PostgreSQL: concorrencia, consumo unico, revogacao e preservacao',async()=>{
 assert.equal(process.env.MAGIKA_CI_DRENAGEM,'SIM');assert.equal(process.env.GITHUB_ACTIONS,'true')
 const {Client}=(await import(process.env.MAGIKA_PG_MODULE)).default
 const config={host:'127.0.0.1',port:55437,database:'magika_drenagem_ci',user:'postgres',password:'fixture-ci-only'}
 const a=new Client(config),b=new Client(config);await a.connect();await b.connect()
 try{
  assert.equal((await a.query('SELECT current_database() AS db')).rows[0].db,config.database)
  await a.query(await readFile(new URL('./custodia-suplementar-m08-lab.sql',import.meta.url),'utf8'))
  const kp=generateKeyPairSync('ed25519'),kr=generateKeyPairSync('ed25519')
  const fp=createHash('sha256').update(kr.publicKey.export({type:'spki',format:'der'})).digest('hex')
  const sign64=(m,k)=>sign(null,Buffer.from(m),k).toString('base64')
  async function fixture(id){
   const now=Date.now(),iso=t=>new Date(t).toISOString()
   const consumidores=[{id:'p',tipo:'produtor'},{id:'c',tipo:'consumidor'}]
   const filas=Object.fromEntries(['criacao','inclusao','remocao','notificacao'].map(f=>[f,{leasesVigentes:0,leasesExpirados:0,emTransito:0,indeterminadas:0,pendentesSemTriagem:0,falhasSemTriagem:0}]))
   const coleta={instante:iso(now-2000),cronAtivo:0,acoesDesconhecidas:0,evidencia:{snapshotConsistente:true,filas}}
   const contexto={janela:id,destino:'fixture',backend:'a'.repeat(40),frontend:'b'.repeat(40),candidato:'c'.repeat(64),inventario:hashEvidencia(consumidores),snapshot:hashEvidencia(coleta)}
   const manifesto=gerarManifestoSuplementar(contexto)
   const bytes=Buffer.from('fixture'),artefato=createHash('sha256').update(bytes).digest('hex')
   const politica={consumidores,revisores:{a:kp.publicKey,b:kr.publicKey},pessoas:{a:'pessoa-a',b:'pessoa-b'},revisoresPorTipo:{suspensao:['b'],portao:['b']},executores:{},autoresTriagem:['a'],revisoresTriagem:['b']}
   const criar=(tipo,sujeito)=>{politica.executores[tipo+':'+sujeito]='a';const e={...contexto,tipo,sujeito,estado:'APROVADO',emitidaEm:iso(now-1000),expiraEm:iso(now+60000),artefato,revisor:'b'};e.assinatura=sign64(mensagemEvidencia(e),kr.privateKey);return e}
   const evidencias=[...['p','c','cron'].map(x=>criar('suspensao',x)),...manifesto.portoes.map(x=>criar('portao',x))]
   const r={versao:1,janela:id,destino:'fixture',snapshot:contexto.snapshot,fila:'notificacao',operacaoRef:'e'.repeat(64),decisao:'OBSOLESCENCIA_COMPROVADA',motivoCodigo:'fixture',artefato,autor:'a',revisor:'b',instante:iso(now-500),anterior:zero}
   r.assinaturaAutor=sign64(mensagemTriagem(r),kp.privateKey);r.assinaturaRevisor=sign64(mensagemTriagem(r),kr.privateKey)
   await abrirJanela(a,id,contexto,iso(now-60000),iso(now+120000))
   const cp={janela:id,snapshot:contexto.snapshot,anterior:{quantidade:0,cabeca:zero},proximo:{quantidade:1,cabeca:hashRegistroTriagem(r)}}
   return {args:{contexto,coleta,manifesto,politica,evidencias,artefatos:new Map([[artefato,bytes]]),triagem:[r]},cp}
  }
  const x=await fixture('j1')
  const concorrentes=await Promise.allSettled([avancarCheckpoint(a,x.cp),avancarCheckpoint(b,x.cp)])
  assert.equal(concorrentes.filter(v=>v.status==='fulfilled').length,1)
  const resultados=await Promise.all([consumirPacote(a,x.args),consumirPacote(b,x.args)])
  assert.equal(resultados.filter(r=>r.consumida).length,1);assert.ok(resultados.every(r=>r.autorizado===false))
  await assert.rejects(abrirJanela(a,'j1',x.args.contexto,new Date(),new Date(Date.now()+60000)))
  const y=await fixture('j2');await avancarCheckpoint(a,y.cp);await revogarChave(a,fp)
  assert.equal((await consumirPacote(b,y.args)).resultado,'BLOQUEADO')
  assert.equal(await encerrarJanela(a,'j2'),true)
  assert.equal((await consumirPacote(b,y.args)).resultado,'BLOQUEADO')
  const {rows}=await a.query('SELECT id,estado FROM evidencia_m08.janelas ORDER BY id')
  assert.deepEqual(rows,[{id:'j1',estado:'CONSUMIDA'},{id:'j2',estado:'ENCERRADA'}])
 }finally{await Promise.all([a.end(),b.end()])}
})
