import assert from 'node:assert/strict'
import { randomUUID,createHash } from 'node:crypto'
import { tmpdir } from 'node:os'
import { test } from 'node:test'
import { avaliarPreflight } from '../database/admin/etapa15/inventario-preflight-pos-h1.mjs'
import { validarConfiguracoesWorkers } from '../src/iniciarWorkerOperacional.js'
import { catalogo,comparar,criterios } from '../database/admin/etapa15/comparar-catalogo.mjs'

test('preflight diferencia histórico inesperado, titularidade e ausência de autorização',()=>{
 const inventario={migrations:[{version:'20261101',name:'base'}],cron:[]}
 const hashes=Object.fromEntries(Object.entries(inventario).map(([nome,valor])=>[
  nome,createHash('sha256').update(JSON.stringify(valor)).digest('hex')]))
 const referencia={hashes,migrations:inventario.migrations,candidatas:['20261102']}
 assert.deepEqual(avaliarPreflight({inventario,historico:[],semTitular:[]},referencia).resultado,'COMPATIVEL_COM_REFERENCIA')
 const r=avaliarPreflight({inventario:{...inventario,migrations:[...inventario.migrations,{version:'20261102'}]},
   historico:[{operacao_id:randomUUID()}],semTitular:[{operacao_id:randomUUID()}]},referencia)
 assert.equal(r.autorizado,false)
 assert.equal(r.resultado,'BLOQUEADO')
 assert.deepEqual(r.divergencias.map(d=>d.tipo),['inventario_divergente','historico_divergente',
  'candidata_ja_aplicada','historico_ambiguo','titularidade_ausente'])
})
test('preflight detecta RLS inesperada',async()=>{
 const dados={...catalogo,policies:[{schemaname:'public',tablename:'alunos',policyname:'extra',roles:['anon'],
   cmd:'SELECT',qual:'true',with_check:null,permissive:'PERMISSIVE'}]}
 const porConsulta=new Map(Object.entries(criterios).map(([nome,[sql]])=>[sql,dados[nome]]))
 await assert.rejects(comparar({query:async sql=>({rows:porConsulta.get(sql)})}),/diverge/)
})
test('configuração coordenada recusa duplicidade e segredo privilegiado',()=>{
 const base={SUPABASE_URL:'http://127.0.0.1:40000',SUPABASE_PUBLISHABLE_KEY:'sb_publishable_fixture',
  WORKER_AUTH_PASSWORD:'fixture',WORKER_BOT_ID:randomUUID(),WORKER_SESSAO_ID:randomUUID(),
  WA_AUTH_DIR:tmpdir(),WA_CONTA_AUTORIZADA:'5581999900111'}
 const cfg=Object.fromEntries(['notificacao','inclusao','remocao','criacao'].map(p=>[
   p,{...base,WORKER_AUTH_EMAIL:p+'@example.invalid',WORKER_OPERACIONAL_ID:randomUUID()}]))
 assert.ok(validarConfiguracoesWorkers(cfg))
 assert.throws(()=>validarConfiguracoesWorkers({...cfg,criacao:cfg.remocao}),/distintas/)
 assert.throws(()=>validarConfiguracoesWorkers({...cfg,criacao:{...cfg.criacao,SUPABASE_SECRET_KEY:'fixture'}}),/não autorizada/)
})
