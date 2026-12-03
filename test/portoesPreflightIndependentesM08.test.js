import test from 'node:test'
import assert from 'node:assert/strict'
import { avaliarPreflight, resumirInventario } from '../database/admin/etapa15/inventario-preflight-pos-h1.mjs'

// Synthetic evidence only. Never contacts the destination or authorizes DDL.
function fixture() {
  const inventario = {
    schemas: [{nspname:'public',acl:'baseline'}],
    papeis: [{rolname:'worker_sintetico',rolbypassrls:false}],
    memberships: [{papel:'worker_sintetico',membro:'authenticator'}],
    objetos: [{objeto:'fila_sintetica',rls:true}],
    politicas: [{policyname:'restrita'}],
    dependencias: [{rotina:'rpc_sintetica'}],
    migrations: [{version:'1',name:'base'},{version:'2',name:'segunda'}],
    cron: [{jobid:1,active:false,schedule:'0 11 * * *'}]
  }
  return { leitura:{inventario,historico:[],semTitular:[]},
    referencia:{migrations:structuredClone(inventario.migrations),candidatas:['3'],
      hashes:Object.fromEntries(Object.entries(resumirInventario(inventario)).map(([k,v])=>[k,v.sha256]))} }
}
function bloqueado(leitura,referencia,componente,tipo) {
  const r=avaliarPreflight(leitura,referencia)
  assert.equal(r.autorizado,false)
  assert.equal(r.resultado,'BLOQUEADO')
  assert.ok(r.divergencias.some(d=>d.componente===componente&&d.tipo===tipo))
}
test('compatibilidade de inventario nunca autoriza implantacao',()=>{
  const {leitura,referencia}=fixture()
  const r=avaliarPreflight(leitura,referencia)
  assert.equal(r.resultado,'COMPATIVEL_COM_REFERENCIA')
  assert.equal(r.autorizado,false)
})
for(const componente of Object.keys(fixture().leitura.inventario)){
  test('hash ausente bloqueia: '+componente,()=>{
    const {leitura,referencia}=fixture()
    delete referencia.hashes[componente]
    bloqueado(leitura,referencia,componente,'inventario_divergente')
  })
  test('alteracao do inventario bloqueia: '+componente,()=>{
    const {leitura,referencia}=fixture()
    leitura.inventario[componente].push({fixture:'alterada'})
    bloqueado(leitura,referencia,componente,'inventario_divergente')
  })
}
test('cron reativado apos coleta bloqueia',()=>{
  const {leitura,referencia}=fixture()
  leitura.inventario.cron[0].active=true
  bloqueado(leitura,referencia,'cron','inventario_divergente')
})
test('migration candidata aplicada bloqueia',()=>{
  const {leitura,referencia}=fixture()
  referencia.candidatas=['2']
  bloqueado(leitura,referencia,'migrations','candidata_ja_aplicada')
})
test('ordem alterada do historico bloqueia',()=>{
  const {leitura,referencia}=fixture()
  leitura.inventario.migrations.reverse()
  bloqueado(leitura,referencia,'migrations','historico_divergente')
})
test('historico ambiguo impede compatibilidade',()=>{
  const {leitura,referencia}=fixture()
  leitura.historico.push({fixture:'ambiguo'})
  bloqueado(leitura,referencia,'criacao','historico_ambiguo')
})
test('titularidade ausente impede compatibilidade',()=>{
  const {leitura,referencia}=fixture()
  leitura.semTitular.push({fixture:'sem titular'})
  bloqueado(leitura,referencia,'criacao','titularidade_ausente')
})
test('referencia incompleta falha fechada',()=>{
  const {leitura}=fixture()
  assert.throws(()=>avaliarPreflight(leitura,{}))
})
