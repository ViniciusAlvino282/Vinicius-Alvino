import assert from 'node:assert/strict'
import { spawnSync } from 'node:child_process'
import { randomUUID } from 'node:crypto'
import { readFileSync } from 'node:fs'
import { setTimeout as sleep } from 'node:timers/promises'
import { Client } from 'pg'
import { verificarContratosWorkers } from './contratos_workers_etapa15.mjs'

const base = new URL('../../', import.meta.url)
export const migrations = [
 '20261120120000_idempotencia_inicio_criacao_grupo',
 '20261120121000_criacao_grupo_multiplos_participantes',
 '20261126120000_restringe_renovacao_grupo_contratado',
 '20261126121000_restringe_exposicao_lease_criacao_grupo',
 '20261126122000_encadeia_periodos_renovacao',
 '20261126123000_consolida_regras_renovacao',
 '20261126124000_unifica_elegibilidade_operacional',
 '20261126125000_autoriza_mutacoes_e_compensacao',
 '20261126126000_correlacao_hibrida_criacao',
 '20261126127000_protege_jid_insercao_criacao',
 '20261126128000_restringe_reinsercao_vigencia_efetiva'
]
export { sqlAtomico } from './sql_atomico_etapa15.mjs'
import { sqlAtomico } from './sql_atomico_etapa15.mjs'
const ler = path => readFileSync(new URL(path,base),'utf8')
const executar = (psql,path) => { console.log('INICIO '+path); psql(ler(path)); console.log('OK '+path) }

export async function ensaiarAcl(psql, comparar) {
 for (const nome of ['ensaio-revogacao-truncate','ensaio-revogacao-execute-privado']) {
  executar(psql,'database/admin/etapa15/'+nome+'.sql')
  await comparar()
 }
}

async function concorrenciaCriacao(a,connectionString) {
 const b = new Client({connectionString,statement_timeout:12000})
 const turma = '33333333-3333-4333-8333-333333333301'
 const sql = 'select status, operacao_id, lease_token from public.reservar_criacao_grupo_whatsapp($1,$2,240)'
 const wa = randomUUID(), wb = randomUUID()
 let pendente
 await b.connect()
 try {
  await a.query('BEGIN')
  const {rows:[primeira]} = await a.query(sql,[turma,wa])
  assert.equal(primeira.status,'reserva_adquirida')
  assert.ok(primeira.lease_token)
  const {rows:[pid]} = await b.query('select pg_backend_pid() as id')
  pendente = b.query(sql,[turma,wb]).then(r=>({r}),e=>({e}))
  let bloqueada = false
  for(let i=0;i<40;i++){
   const {rows:[estado]} = await a.query('select pg_backend_pid()=any(pg_blocking_pids($1)) as bloqueada',[pid.id])
   if(estado.bloqueada){ bloqueada=true; break }
   await sleep(100)
  }
  assert.ok(bloqueada,'Segunda reserva não aguardou a primeira')
  await a.query('COMMIT')
  const resultado = await pendente
  if(resultado.e) throw resultado.e
  const [segunda] = resultado.r.rows
  assert.equal(segunda.status,'processando')
  assert.equal(segunda.operacao_id,primeira.operacao_id)
  assert.equal(segunda.lease_token,null)
  console.log('OK concorrência de reservas: uma operação, sem exposição do token')
 } finally {
  await a.query('ROLLBACK')
  if(pendente) await pendente
  await b.end()
 }
}

async function negativasAutorizacao(client) {
 const chamadas = [
  'reservar_criacao_grupo_whatsapp_multipla(null::uuid,null::uuid,240,2)',
  'confirmar_criacao_grupo_whatsapp_multipla(null::uuid,null::uuid,null::uuid,null::jsonb)',
  'reconciliar_criacao_grupo_whatsapp_multipla(null::uuid,null::jsonb)',
  'recuperar_jid_criacao_whatsapp(null::uuid,null::uuid,null::text,null::jsonb,null::jsonb)',
  'validar_primeira_concessao_antes_mutacao_whatsapp(null::uuid,null::uuid,null::uuid,null::text)',
  'validar_renovacao_antes_mutacao_whatsapp(null::uuid,null::uuid,null::uuid)',
  'proxima_compensacao_whatsapp()',
  'preparar_correlacao_criacao_whatsapp(null::uuid,null::uuid,null::uuid,null::text,null::text,null::text,null::text)',
  'transicionar_mutacao_whatsapp(null::uuid,null::uuid,null::uuid,null::text,null::text)'
 ]
 for(const papel of ['anon','authenticated']) {
  for(const chamada of chamadas) {
   await client.query('BEGIN')
   try {
    await client.query('SET LOCAL ROLE '+papel)
    await assert.rejects(client.query('SELECT public.'+chamada), {code:'42501'})
   } finally { await client.query('ROLLBACK') }
  }
 }
 console.log('OK 18 negativas de execução por papéis não operacionais')
}

export async function ensaiarCandidato({client,connectionString,psql,container,database,modo='ensaiar-workers-candidato'}) {
 for(const nome of migrations) {
  console.log('INICIO '+nome)
  psql(sqlAtomico(ler('database/migrations/'+nome+'.sql')))
  console.log('OK '+nome)
 }
 await verificarContratosWorkers(client,{modo:'candidato'})
 console.log('OK nove contratos candidatos: assinatura, retorno e ACL')
 await negativasAutorizacao(client)
 const concorrencias = {
  'concorrencia-renovacao': ['renovacoes_sobreposicao_fixture','run_renovacoes_consolidadas_concorrencia'],
  'concorrencia-compensacao': ['renovacoes_sobreposicao_fixture','run_autorizacao_compensacao_concorrencia'],
  'concorrencia-correlacao': ['fixtures_concorrencia_local','run_correlacao_concorrencia']
 }
 if (Object.hasOwn(concorrencias,modo)) {
  const [fixture,script] = concorrencias[modo]
  executar(psql,'database/tests/'+fixture+'.sql')
  const resultado = spawnSync(process.execPath,['database/tests/'+script+'.mjs',database,container],{stdio:'inherit',timeout:180000})
  if(resultado.error) throw resultado.error
  assert.equal(resultado.status,0,'Concorrência falhou: '+modo)
  if(modo==='concorrencia-renovacao'){
   executar(psql,'database/tests/fixtures_concorrencia_local.sql')
   const condicional=spawnSync(process.execPath,['--test','test/concorrenciaRenovacaoEtapa14.test.js'],{
    stdio:'inherit',timeout:65000,
    env:{...process.env,MAGIKA_CONCORRENCIA_DATABASE_URL:connectionString,MAGIKA_CONCORRENCIA_DESCARTAVEL:'SIM'}
   })
   if(condicional.error)throw condicional.error
   assert.equal(condicional.status,0,'Regressão condicional de renovação falhou')
   const antesH1=await client.query("SELECT attname FROM pg_attribute WHERE attrelid='public.operacoes_criacao_grupo_whatsapp'::regclass AND attname='execucao_integracao_id' AND NOT attisdropped")
   assert.equal(antesH1.rowCount,0)
   await client.query('BEGIN')
   try {
    const {rows:[op]}=await client.query(`INSERT INTO public.operacoes_criacao_grupo_whatsapp
      (turma_id,nome_grupo,primeiro_aluno_id,primeira_matricula_id,primeiro_pagamento_id,status,resultado)
      SELECT m.turma_id,'Fixture pos H1',p.aluno_id,m.id,p.id,'indeterminada',
        '{"reconciliacao":{"consulta_conclusiva":false}}'
      FROM public.pagamentos p JOIN public.matriculas m ON m.id=p.matricula_id
      WHERE m.turma_id is not null ORDER BY p.id LIMIT 1 RETURNING id`)
    assert.ok(op)
    const {inventariarPreflight}=await import('../admin/etapa15/inventario-preflight-pos-h1.mjs')
    const historico=await inventariarPreflight(client)
    assert.ok(historico.historico.some(r=>r.operacao_id===op.id))
    assert.ok(historico.semTitular.some(r=>r.operacao_id===op.id))
    console.log('OK preflight histórico identifica ambiguidade e ausência de titular na base sem coluna de integração')
   } finally {await client.query('ROLLBACK')}
  }
  return
 }
 assert.equal(modo,'ensaiar-workers-candidato')
 for(const nome of ['fixtures_concorrencia_local','expiracao_lease_local','expiracao_leases_lote_etapa15','reentrada_token_criacao_grupo_local','criacao_multipla_local','correlacao_hibrida_criacao','renovacoes_sobreposicao_fixture','renovacoes_consolidadas','autorizacao_compensacao_whatsapp','reinsercao_vigencia_efetiva']) {
  executar(psql,'database/tests/'+nome+'.sql')
 }
 executar(psql,'database/tests/politica_tentativas_bot_etapa15.sql')
 // Cada psql usa conexao independente. Aplicacao estatica com COMMIT, teste funcional
 // em transacao propria e reversao em outra conexao, sem alterar a suite legada.
 const politica='database/admin/etapa15/candidata-limite-tentativas-'
 executar(psql,politica+'aplicar.sql')
 try {
  executar(psql,'database/tests/politica_tentativas_estatica_etapa15.sql')
  // Consulta administrativa isolada; usar fixtures e papeis sinteticos.
  executar(psql,'database/admin/etapa15/candidata-consulta-tentativas-esgotadas.sql')
  try {
   executar(psql,'database/tests/consulta_tentativas_esgotadas_etapa15.sql')
  } finally {
   psql('BEGIN; DROP FUNCTION public.crm_listar_tentativas_esgotadas(integer); DROP FUNCTION magika_private.crm_listar_tentativas_esgotadas(integer); COMMIT;')
  }
 } finally {
  executar(psql,politica+'reverter.sql')
 }

 executar(psql,'database/admin/etapa15/candidata-identidade-worker.sql')
 try {
  executar(psql,'database/tests/identidade_worker_operacional_etapa15.sql')
  executar(psql,politica+'aplicar.sql')
  try {
   executar(psql,'database/admin/etapa15/candidata-identidade-reivindicacoes.sql')
   try {
    executar(psql,'database/tests/identidade_reivindicacoes_etapa15.sql')
   } finally {
    executar(psql,politica+'reverter.sql')
    psql('BEGIN; DROP FUNCTION magika_private.limite_worker_vinculado(uuid,text); COMMIT;')
   }
  } catch (erro) {
   throw erro
  }
 } finally {
  psql('BEGIN; DROP FUNCTION public.verificar_worker_operacional(uuid,uuid,uuid,text); DROP FUNCTION magika_private.validar_vinculo_worker_operacional(uuid,uuid,uuid,text); DROP TABLE magika_private.vinculos_workers_operacionais; COMMIT;')
 }
 await concorrenciaCriacao(client,connectionString)
 console.log('Ensaio candidato concluído; não representa autorização de implantação.')
}
