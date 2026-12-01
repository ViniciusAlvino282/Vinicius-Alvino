
import { registerHooks } from 'node:module'

if (!process.send || process.env.MAGIKA_TESTE_CLI !== 'SIM') throw new Error('Loader restrito ao subprocesso de teste.')

const transporte = [
  'function enviar(pedido) {',
  '  return new Promise(resolve => {',
  '    process.once("message", resolve);',
  '    process.send(pedido);',
  '  });',
  '}'
].join(String.fromCharCode(10))

const modulos = {
  '@supabase/supabase-js': transporte + [
    'export function createClient() { return {',
    '  rpc(nome, args) { return enviar({tipo:"rpc", nome, args}); },',
    '  from(tabela) { let colunas, filtro, ordem; const filtros=[];',
    '    const q = {select(c){ colunas=c; return q; }, eq(...f){ filtro??=f; filtros.push(["eq",...f]); return q; },',
    '      in(...f){filtros.push(["in",...f]);return q;}, gt(...f){filtros.push(["gt",...f]);return q;}, then(ok,fail){return enviar({tipo:"select",tabela,colunas,filtro,filtros,ordem,lista:true}).then(ok,fail);}, limit(){return q;}, maybeSingle(){return q.single();}, single(){ return enviar({tipo:"select",tabela,colunas,filtro,filtros,ordem}); },',
    '      order(coluna){ ordem??=coluna; return q; }};',
    '    return q;',
    '  }',
    '}; }'
  ].join(String.fromCharCode(10)),
  './whatsapp.js': transporte + [
    'export function createWhatsApp() {',
    '  const socket = { user:{id:process.env.WA_CONTA_AUTORIZADA},',
    '    groupMetadata(id) { return enviar({tipo:"metadata", id}); },',
    '    groupFetchAllParticipating() { return enviar({tipo:"listar"}); },',

    '    async onWhatsApp(telefone) {return [{exists:true,jid:telefone+"@s.whatsapp.net"}];},',
    '    groupParticipantsUpdate(id, participantes, acao) { return enviar({tipo:"mutar",id,participantes,acao}); },',
    '    groupCreate(nome, participantes) { return enviar({tipo:"criar",nome,participantes}); } };',
    '  return {start(){if(process.env.MAGIKA_TESTE_INCLUSAO==="SIM") process.send({tipo:"abrir_sessao"});}, waitOpen:async()=>{}, stop:async()=>{}, isOpen:()=>true, socket:()=>socket};',
    '}'
  ].join(String.fromCharCode(10))
}

const fsComBarreira = transporte + [
  'export * from "node:fs/promises";',
  'import {open as original} from "node:fs/promises";',
  'export async function open(...args) {',
  '  if (args[1]==="wx") await enviar({tipo:"antes_journal"});',
  '  return original(...args);',
  '}'
].join(String.fromCharCode(10))

registerHooks({
  resolve(specifier, context, next) {

    if (specifier==='node:fs/promises' && context.parentURL?.endsWith('/src/journalCriacaoGrupo.js') &&
        process.env.MAGIKA_TESTE_JOURNAL==='SIM') {
      return {url:'data:text/javascript,'+encodeURIComponent(fsComBarreira),shortCircuit:true}
    }
    if (['recuperarCriacaoGrupo','workerCriacaoGrupos','workerInclusaoGrupos','workerGrupos'].some(nome=>context.parentURL?.endsWith('/src/'+nome+'.js')) && Object.hasOwn(modulos,specifier)) {
      return {url:'data:text/javascript,'+encodeURIComponent(modulos[specifier]),shortCircuit:true}
    }
    return next(specifier,context)
  }
})
