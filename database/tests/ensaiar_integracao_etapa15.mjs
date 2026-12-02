import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { spawnSync } from 'node:child_process'
import { migrations,sqlAtomico } from './ensaiar_candidato_workers_etapa15.mjs'
import { verificarContratosIntegracao,auditarPapeisIntegracao } from './contratos_integracao_etapa15.mjs'
const root=new URL('../../',import.meta.url)
const ler=p=>readFileSync(new URL(p,root),'utf8')
const inventario=JSON.parse(ler('database/admin/etapa15/comparacao.json'))
const integracao=inventario.local.filter(x=>x.version>='20261126129000'&&x.version<='20261128010500').sort((a,b)=>a.version.localeCompare(b.version))
export async function ensaiarIntegracao({client,psql,container,database,connectionString,modo}){
 assert.match(container,/^magika-catalogo-[a-f0-9]{10}$/)
 assert.match(database,/^magika_concorrencia_[a-f0-9]{10}$/)
 assert.ok(['integracao-identidade','integracao-revogacao','integracao-contratos','integracao-composicao'].includes(modo))
 assert.equal(integracao.length,25)
 const aplicar=path=>{console.log('INICIO '+path);psql(sqlAtomico(ler(path)));console.log('OK '+path)}
 for(const nome of migrations) aplicar('database/migrations/'+nome+'.sql')
 // Papéis sintéticos do Auth, ausentes da reconstrução original do catálogo.
 await client.query('CREATE ROLE authenticator NOLOGIN NOINHERIT; CREATE ROLE supabase_auth_admin NOLOGIN NOINHERIT')
 aplicar(integracao[0].path)
 // A proposta ja possui BEGIN/COMMIT e comentarios iniciais.
 psql(ler('database/admin/etapa15/proposta-isolamento-crm-integracao.sql'))
 if(modo==='integracao-identidade'){
  psql(ler('database/tests/isolamento_jwt_crm_integracao_etapa15.sql'))
  await auditarPapeisIntegracao(client)
  psql(ler('database/tests/autorizacao_integracao_catalogo_etapa15.sql'))
  psql(ler('database/tests/rpc_administrativas_negativas_etapa15.sql'))
  psql(ler('database/tests/validar_sessoes_revogadas_etapa15.sql'))
  return
 }
 if(modo==='integracao-revogacao'){
  const r=spawnSync(process.execPath,['database/tests/run_autorizacao_integracao_concorrencia.mjs',database,container],{stdio:'inherit',timeout:90000})
  if(r.error) throw r.error
  assert.equal(r.status,0)
  return
 }
 for(const m of integracao.slice(1)) aplicar(m.path)
 console.log('INICIO proposta-isolamento-consultas-crm.sql')
 psql(ler('database/admin/etapa15/proposta-isolamento-consultas-crm.sql'))
 console.log('OK proposta-isolamento-consultas-crm.sql')
 await verificarContratosIntegracao(client)
 await auditarPapeisIntegracao(client)
 psql(ler('database/tests/isolamento_jwt_crm_integracao_etapa15.sql'))
 if(modo==='integracao-composicao'){
  const {ensaiarComposicao}=await import('./ensaiar_composicao_etapa15.mjs')
  await ensaiarComposicao({container,database,connectionString})
  // Ensaio candidato separado, depois da regressao legada no clone descartavel.
  // O banco principal deste modo tambem e descartavel e conserva os bloqueios de integracao.
  const base='database/admin/etapa15/'
  const assinaturas=[
   'integracao_privada.reivindicar_inclusao_especifica(uuid,uuid,integer,uuid,uuid)',
   'integracao_privada.reivindicar_remocao_especifica(uuid,uuid,integer,uuid,uuid)',
   'public.reivindicar_operacoes_grupo_whatsapp(uuid,integer,integer)',
   'public.reivindicar_remocoes_grupo_whatsapp(uuid,integer,integer)'
  ]
  const capturar=async()=>{
   const {rows}=await client.query(`select p.oid::regprocedure::text as assinatura,pg_get_functiondef(p.oid) as ddl,p.proacl::text as acl,p.proowner,p.prosecdef,p.proconfig from pg_proc p where p.oid=any($1::regprocedure[]) order by p.oid`,[assinaturas])
   assert.equal(rows.length,4)
   return rows
  }
  const antes=await capturar()
  psql(ler(base+'candidata-identidade-worker.sql'))
  try {
   psql(ler(base+'candidata-identidade-escopo-composto.sql'))
   try {
    const depois=await capturar()
    for(let i=0;i<antes.length;i++){
     const {ddl:original,...contrato}=antes[i]
     const {ddl:novo,...efetivo}=depois[i]
     assert.deepEqual(efetivo,contrato)
     assert.notEqual(novo,original)
     assert.ok(novo.includes('limite_worker_vinculado'))
     assert.ok(novo.includes('execucao_integracao_id'))
    }
    await verificarContratosIntegracao(client)
    await auditarPapeisIntegracao(client)
    console.log('OK candidato composto: quatro definicoes, proprietarios, ACL e contratos')
   } finally {
    psql('BEGIN;\n'+antes.map(x=>x.ddl+';').join('\n')+'\nDROP FUNCTION magika_private.limite_worker_vinculado(uuid,text);\nCOMMIT;')
    assert.deepEqual(await capturar(),antes)
    console.log('OK reversao das quatro definicoes apos COMMIT')
   }
  } finally {
   psql('BEGIN; DROP FUNCTION magika_private.validar_vinculo_worker_operacional(uuid,uuid,uuid,text); DROP TABLE magika_private.vinculos_workers_operacionais; COMMIT;')
  }
 }
 console.log('Contratos de integração e isolamento verificados no laboratório; sem autorização de implantação.')
}
