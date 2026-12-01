import test from 'node:test'
import assert from 'node:assert/strict'
import {spawn} from 'node:child_process'
import {aguardarComPrazo,observarProcesso,encerrarProcesso} from '../database/tests/processos_homologacao_etapa15.mjs'

test('prazo retorna valor e preserva erro original',async()=>{
 assert.equal(await aguardarComPrazo(Promise.resolve(42),100,'teste'),42)
 const erro=new Error('original')
 await assert.rejects(aguardarComPrazo(Promise.reject(erro),100,'teste'),e=>e===erro)
})
test('prazo expirado executa callback uma vez',async()=>{
 let chamadas=0
 await assert.rejects(aguardarComPrazo(new Promise(()=>{}),20,'fixture',()=>chamadas++),/Tempo limite: fixture/)
 assert.equal(chamadas,1)
})
test('encerra subprocesso normal',async()=>{
 const p=spawn(process.execPath,['-e','process.stdin.resume()'],{stdio:['pipe','ignore','ignore']})
 const fim=observarProcesso(p)
 assert.equal((await encerrarProcesso(p,fim)).codigo,0)
})
test('rejeita código de saída não zero',async()=>{
 const p=spawn(process.execPath,['-e','process.exit(7)'],{stdio:['pipe','ignore','ignore']})
 const fim=observarProcesso(p)
 p.stdin.on('error',()=>{})
 await fim
 await assert.rejects(encerrarProcesso(p,fim),/sem sucesso/)
})
test('prazo força encerramento e confirma saída',async()=>{
 const p=spawn(process.execPath,['-e','setInterval(()=>{},1000)'],{stdio:['pipe','ignore','ignore']})
 const fim=observarProcesso(p)
 p.stdin.on('error',()=>{})
 await assert.rejects(encerrarProcesso(p,fim,{prazo:50,prazoForcado:5000}),/Tempo limite/)
 const resultado=await fim
 assert.notEqual(resultado.codigo,0)
})
