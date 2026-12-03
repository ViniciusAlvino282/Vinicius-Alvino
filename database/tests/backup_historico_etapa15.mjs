import assert from 'node:assert/strict'
import { createHash, randomBytes } from 'node:crypto'
import { spawnSync } from 'node:child_process'
import { readFileSync } from 'node:fs'
import { verificarRestauracaoIndependente } from './restauracao_independente_etapa15.mjs'
import { prepararRecuperacaoCoordenada } from './recuperacao_coordenada_etapa15.mjs'
import { gerarCandidatoBlocoB } from '../admin/etapa15/gerar-candidato-bloco-b.mjs'

// Ensaio exclusivamente sintetico. Nunca imprimir dumps, chaves ou dados.
export function verificarBackupHistorico({container,database}) {
 assert.match(container,/^magika-catalogo-[a-f0-9]{10}$/)
 assert.match(database,/^magika_concorrencia_[a-f0-9]{10}$/)
 const clone=database+'_hist_'+randomBytes(4).toString('hex')
 const arquivo='/tmp/'+clone+'.dump'
 const exec=(args,input)=>{
  const r=spawnSync('docker',['exec','-i',container,...args],{input,encoding:'utf8',timeout:60000,maxBuffer:32*1024*1024})
  if(r.error||r.status!==0) {
   const estado=/ERROR:\s+([0-9A-Z]{5}):/.exec(r.stderr||'')?.[1] || 'indisponivel'
   throw Error('Falha no ensaio de backup: '+args[0]+'; SQLSTATE='+estado+'; exit='+r.status)
  }
  return r.stdout
 }
 const sql=(db,input)=>exec(['psql','-XAtq','-U','postgres','-d',db,'-v','ON_ERROR_STOP=1','-v','VERBOSITY=verbose','-f','-'],input).trim()
 const hash=x=>createHash('sha256').update(x).digest('hex')
 const tabelas=['public.alunos','public.notificacoes','magika_private.tentativas_notificacao','magika_private.evidencias_notificacao','magika_private.investigacoes_notificacao','magika_private.decisoes_notificacao','magika_private.auditoria_recuperacao_journal_notificacao','magika_private.chaves_recuperacao_journal_notificacao']
 const snapshot=db=>tabelas.map(t=>{
  const resultado=sql(db,'SELECT count(*)::text || chr(58) || encode(sha256(convert_to(coalesce(jsonb_agg(to_jsonb(x) ORDER BY to_jsonb(x))::text,\'[]\'),\'UTF8\')),\'hex\') FROM '+t+' x;')
  assert.match(resultado,/^[0-9]+:[a-f0-9]{64}$/)
  return resultado
 })
 const dumpSchema=db=>hash(exec(['pg_dump','-U','postgres','--schema-only','--quote-all-identifiers',db]).replace(/^\\(?:un)?restrict\b.*$/gm,''))
 let criado=false
 try {
  // A origem nao recebe fixtures persistentes. Clonar antes de popular.
  exec(['createdb','-U','postgres','-T','template0',clone])
  criado=true
  exec(['sh','-c','umask 077; exec pg_dump "$@"','sh','-U','postgres','-Fc','-f',arquivo,database])
  assert.equal(exec(['stat','-c','%a',arquivo]).trim(),'600','Dump com permissoes inadequadas')
  exec(['pg_restore','-U','postgres','--exit-on-error','-d',clone,arquivo])
  // A concorrencia anterior ja persistiu investigacao, decisao e conflito.
  // A fixture de consultas pressupoe fila vazia; nao executar sobre esse estado.
  for(const nome of ['custodia_journal_notificacao_etapa15.sql']){
   const fixture=readFileSync(new URL(nome,import.meta.url),'utf8')
   assert.match(fixture,/ROLLBACK;\s*$/)
   sql(clone,fixture.replace(/ROLLBACK;\s*$/,'COMMIT;'))
  }
  const recuperacao=prepararRecuperacaoCoordenada(input=>sql(clone,input))
  const antes=snapshot(clone)
  for(const valor of antes) assert.ok(Number(valor.split(':')[0])>0,'Fixture sem registros persistidos')
  const schemaAntes=dumpSchema(clone)
  assert.throws(()=>sql(clone,gerarCandidatoBlocoB().reversao),/SQLSTATE=55000/)
  assert.deepEqual(snapshot(clone),antes,'Bloqueio alterou historicos, reservas ou chaves')
  assert.equal(dumpSchema(clone),schemaAntes,'Bloqueio alterou contratos ou permissoes')
  console.log('OK C4: reversao pos-COMMIT bloqueada com historicos e catalogo preservados')
  exec(['sh','-c','umask 077; exec pg_dump "$@"','sh','-U','postgres','-Fc','-f',arquivo,clone])
  assert.equal(exec(['stat','-c','%a',arquivo]).trim(),'600','Dump com permissoes inadequadas')
  const retorno=recuperacao.simularEfeito()
  const restaurado=clone+'_r'
  let criadoR=false
  try {
   exec(['createdb','-U','postgres','-T','template0',restaurado])
   criadoR=true
   exec(['pg_restore','-U','postgres','--exit-on-error','-d',restaurado,arquivo])
   assert.ok(snapshot(restaurado).every((v,i)=>v===antes[i]),'Dados restaurados divergentes')
   assert.ok(dumpSchema(restaurado)===schemaAntes,'Catalogo restaurado divergente')
   assert.ok(snapshot(clone).every((v,i)=>v===antes[i]),'Origem alterada pelo backup')
   console.log('OK backup pos-COMMIT: oito tabelas e catalogo preservados no mesmo cluster')
   verificarRestauracaoIndependente({container,database:clone,arquivo,snapshot,dumpSchema,
    reconciliar:sqlRestaurado=>recuperacao.reconciliar(sqlRestaurado,retorno)})
  } finally {
   if(criadoR) exec(['dropdb','-U','postgres','--force',restaurado])
  }
 } finally {
  try { if(criado) exec(['dropdb','-U','postgres','--force',clone]) }
  finally {
   exec(['rm','-f',arquivo])
   exec(['test','!','-e',arquivo])
   console.log('OK descarte LAB dump sintetico; permissoes 600 verificadas quando criado')
  }
 }
}
