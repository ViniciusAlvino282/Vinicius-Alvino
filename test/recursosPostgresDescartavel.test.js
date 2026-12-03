import assert from 'node:assert/strict'
import test from 'node:test'
import { recursosPostgresDescartavel } from '../database/tests/recursos_postgres_descartavel.mjs'

const nome='magika-catalogo-0123456789'
const volume=nome+'-pgdata'
function dockerFalso({falhaRun=false,falhaRemocao=false,preexistente=false}={}){
 const estado={container:false,volume:preexistente,etiquetaVolume:preexistente?'terceiro':'',etiquetaContainer:'',remocoes:[]}
 const etiqueta=args=>args[args.indexOf('--label')+1].split('=')[1]
 const docker=args=>{
  if(args[0]==='ps')return estado.container?nome:''
  if(args[0]==='volume'&&args[1]==='ls')return estado.volume?volume:''
  if(args[0]==='volume'&&args[1]==='create'){
   estado.volume=true;estado.etiquetaVolume=etiqueta(args);return volume
  }
  if(args[0]==='volume'&&args[1]==='inspect')return estado.etiquetaVolume
  if(args[0]==='volume'&&args[1]==='rm'){
   if(falhaRemocao)throw Error('falha simulada')
   estado.remocoes.push(args[2]);estado.volume=false;return volume
  }
  if(args[0]==='run'){
   if(falhaRun)throw Error('falha simulada')
   assert.ok(!args.includes('--rm'),'Remocao automatica concorreria com verificacao de propriedade')
   assert.ok(args.includes('type=volume,source='+volume+',target=/var/lib/postgresql/data'))
   estado.container=true;estado.etiquetaContainer=etiqueta(args);return 'id'
  }
  if(args[0]==='inspect')return estado.etiquetaContainer
  if(args[0]==='stop'){
   assert.equal(estado.container,true);estado.parado=true;return nome
  }
  if(args[0]==='rm'){
   assert.equal(estado.parado,true,'Container deve ser parado antes da remocao')
   estado.remocoes.push(args[1]);estado.container=false;return nome
  }
  throw Error('Comando inesperado: '+args[0])
 }
 return {docker,estado}
}
test('remove somente container e volume da propria rodada',()=>{
 const {docker,estado}=dockerFalso()
 const r=recursosPostgresDescartavel(docker,nome)
 r.iniciar();r.limpar()
 assert.deepEqual(estado.remocoes,[nome,volume])
 assert.equal(estado.container,false)
 assert.equal(estado.volume,false)
})
test('limpa volume criado quando container nao inicia',()=>{
 const {docker,estado}=dockerFalso({falhaRun:true})
 const r=recursosPostgresDescartavel(docker,nome)
 assert.throws(()=>r.iniciar(),/falha simulada/)
 r.limpar()
 assert.deepEqual(estado.remocoes,[volume])
})
test('recusa volume preexistente sem removelo',()=>{
 const {docker,estado}=dockerFalso({preexistente:true})
 const r=recursosPostgresDescartavel(docker,nome)
 assert.throws(()=>r.iniciar(),/ja existe/)
 r.limpar()
 assert.equal(estado.volume,true)
 assert.deepEqual(estado.remocoes,[])
})
test('recusa remover volume cuja etiqueta mudou',()=>{
 const {docker,estado}=dockerFalso()
 const r=recursosPostgresDescartavel(docker,nome)
 r.iniciar()
 estado.etiquetaVolume='terceiro'
 assert.throws(()=>r.limpar(),/volume de terceiros/)
 assert.equal(estado.volume,true)
 assert.deepEqual(estado.remocoes,[nome])
})
test('falha de limpeza impede aprovacao',()=>{
 const {docker,estado}=dockerFalso({falhaRemocao:true})
 const r=recursosPostgresDescartavel(docker,nome)
 r.iniciar()
 assert.throws(()=>r.limpar(),/falha simulada/)
 assert.equal(estado.volume,true)
})
