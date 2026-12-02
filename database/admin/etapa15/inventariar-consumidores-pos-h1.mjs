import assert from 'node:assert/strict'
import { execFileSync } from 'node:child_process'
import { readFileSync, writeFileSync } from 'node:fs'
import { gerarPacote } from './gerar-pacote-operacional.mjs'

const [appsmith,saida]=process.argv.slice(2)
assert.ok(appsmith&&saida,'Informe checkout Appsmith e destino JSON')
const ref='84fdc380b21f75484dffc2f2474f43654ccaddd3'
const git=(cwd,...args)=>execFileSync('git',args,{cwd,encoding:'utf8',maxBuffer:8*1024*1024})
const ler=p=>readFileSync(new URL('../../../'+p,import.meta.url),'utf8')
const pacote=gerarPacote({incluirComposicaoH1:true}).manifesto
const caminhos=git(process.cwd(),'ls-files').trim().split(/\r?\n/)
const app=git(appsmith,'ls-tree','-r','--name-only',ref).trim().split(/\r?\n/)
const acoes=app.filter(p=>/\/queries\/[^/]+\/metadata\.json$/.test(p)).map(p=>{
 const a=JSON.parse(git(appsmith,'show',ref+':'+p)).unpublishedAction
 const rpc=/\/rpc\/([a-z0-9_]+)/i.exec(a?.actionConfiguration?.path??'')?.[1]??null
 return {arquivo:p,acao:a?.name,rpc}
})
const acl=ler('database/admin/etapa15/candidata-rpc-workers-operacionais.sql').split('REVOKE EXECUTE ON FUNCTION').at(-1)
const revogadas=[...acl.matchAll(/public\.([a-z_]+)\(/g)].map(m=>m[1])
const sql=pacote.migrations.map(({path})=>({path,refs:[...new Set([...ler(path).matchAll(
 /\b(?:public|magika_private|integracao_privada)\.([a-z_][a-z_0-9]*)/gi)].map(m=>m[0].toLowerCase()))].sort()}))
const definicoes=caminhos.filter(p=>/catalogo-crm-20261201\/functions-\d+\.json$/.test(p)).flatMap(p=>JSON.parse(ler(p)))
const mapa=new Map()
for(const f of definicoes){
 const chave=f.proname
 const deps=mapa.get(chave)??new Set()
 for(const m of f.definition.matchAll(/\b(?:public|magika_private|integracao_privada)\.([a-z_][a-z_0-9]*)\s*\(/gi))deps.add(m[1])
 mapa.set(chave,deps)
}
function dependencias(nome,visitados=new Set()){
 if(visitados.has(nome))return visitados
 visitados.add(nome)
 for(const dep of mapa.get(nome)??[])dependencias(dep,visitados)
 return visitados
}
const impacto=acoes.filter(a=>a.rpc).map(a=>({...a,
 assinaturasRevogadasPorNome:[...dependencias(a.rpc)].filter(n=>revogadas.includes(n)).sort()
})).filter(a=>a.assinaturasRevogadasPorNome.length)
const node=caminhos.filter(p=>/^src\/.*\.js$/.test(p)).map(p=>({arquivo:p,
 referenciasRpc:[...new Set([...ler(p).matchAll(/\b(?:rpc|executarRpc)\(\s*['"]([a-z_]+)['"]/g)].map(m=>m[1]))].sort(),
 referenciaPrivilegiada:/SUPABASE_SECRET_KEY|SERVICE_ROLE_KEY/.test(ler(p))}))
const resultado={appsmith:ref,metodo:'Inventário estático lexical. Não comprova atividade nem resolve SQL dinâmico e sobrecargas.',
 acoes,impacto,saidasNode:node,powershell:caminhos.filter(p=>p.endsWith('.ps1')),
 workflows:caminhos.filter(p=>p.startsWith('.github/workflows/')),
 configuracoesDeploy:caminhos.filter(p=>/deploy|dockerfile|compose|\.service$/i.test(p)),
 scripts:JSON.parse(ler('package.json')).scripts,sql,
 atividade:'Execução de produção e consumidores externos dependem de confirmação formal na janela. Cron é inventariado em preflight autorizado.'}
writeFileSync(saida,JSON.stringify(resultado,null,2)+'\n',{flag:'wx'})
console.log(JSON.stringify({acoes:acoes.length,rpcs:new Set(acoes.flatMap(a=>a.rpc?[a.rpc]:[])).size,impactos:impacto.length}))
