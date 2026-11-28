
import assert from 'node:assert/strict'
import { spawn } from 'node:child_process'
import { randomBytes, randomUUID } from 'node:crypto'
import { once } from 'node:events'
import { mkdtemp, readdir, rm } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { test } from 'node:test'
import { criarJournalCriacao } from '../src/journalCriacaoGrupo.js'

test('processo morto durante escrita do journal deixa temporario excluido da leitura', {timeout:10000}, async t => {
  const diretorio=await mkdtemp(join(tmpdir(),'magika-journal-parcial-'))
  t.after(()=>rm(diretorio,{recursive:true,force:true}))
  const config={diretorio,ambiente:'SIMULACAO',chave:randomBytes(32).toString('hex')}
  const entrada={operacaoId:randomUUID(),turmaId:randomUUID(),referencia:'7K4M9X2P8D6R3N5T',
    conta:'491760000000@s.whatsapp.net',nome:'Fixture [MG-7K4M9X2P8D6R3N5T]',jid:'12345@g.us'}
  const fsInstrumentado=[
    'export * from "node:fs/promises";',
    'import {open as original} from "node:fs/promises";',
    'export async function open(...args) {',
    '  const f=await original(...args);',
    '  if (args[1]==="wx") {',
    '    const escrever=f.writeFile.bind(f);',
    '    f.writeFile=async texto=>{',
    '      await escrever(texto.slice(0,Math.floor(texto.length/2)));',
    '      process.stdout.write("parcial");',
    '      await new Promise(()=>setInterval(()=>{},1000));',
    '    };',
    '  }',
    '  return f;',
    '}'
  ].join(String.fromCharCode(10))
  const urlFs='data:text/javascript,'+encodeURIComponent(fsInstrumentado)
  const modulo=new URL('../src/journalCriacaoGrupo.js',import.meta.url).href
  const codigo=[
    'import {registerHooks} from "node:module";',
    'registerHooks({resolve(id,ctx,next){',
    ' if(id==="node:fs/promises"&&ctx.parentURL?.endsWith("/src/journalCriacaoGrupo.js"))',
    '   return {url:'+JSON.stringify(urlFs)+',shortCircuit:true};',
    ' return next(id,ctx);',
    '}});',
    'const {criarJournalCriacao}=await import('+JSON.stringify(modulo)+');',
    'await criarJournalCriacao('+JSON.stringify(config)+').gravar('+JSON.stringify(entrada)+');'
  ].join(String.fromCharCode(10))
  const filho=spawn(process.execPath,['--input-type=module','-e',codigo],{stdio:['ignore','pipe','inherit']})
  t.after(()=>{if(filho.exitCode===null&&filho.signalCode===null) filho.kill('SIGKILL')})
  const fim=once(filho,'exit')
  const [barreira]=await Promise.race([once(filho.stdout,'data'),fim.then(()=>{throw new Error('Gravador nao alcancou a barreira.')})])
  assert.equal(barreira.toString(),'parcial')
  filho.kill('SIGKILL')
  await fim
  const arquivos=await readdir(join(diretorio,config.ambiente))
  assert.equal(arquivos.length,1)
  assert.match(arquivos[0],/[.]tmp$/)
  const journal=criarJournalCriacao(config)
  assert.equal(await journal.ler(entrada.operacaoId),null)
  await journal.gravar(entrada)
  assert.equal((await journal.ler(entrada.operacaoId)).jid,entrada.jid)
})
