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
 }
 console.log('Contratos de integração e isolamento verificados no laboratório; sem autorização de implantação.')
}
