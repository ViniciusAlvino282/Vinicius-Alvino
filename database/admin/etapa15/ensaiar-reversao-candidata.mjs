import assert from 'node:assert/strict'
import { createHash } from 'node:crypto'
import { readFileSync,writeFileSync } from 'node:fs'
import { migrations,sqlAtomico } from '../../tests/ensaiar_candidato_workers_etapa15.mjs'
import {gerarPacote,bloqueio} from './gerar-pacote-operacional.mjs'
const root = new URL('../../../',import.meta.url)
const hash = data => createHash('sha256').update(data).digest('hex')
export function ensaiarReversaoCandidata({docker,container,database,output}) {
 assert.match(container,/^magika-catalogo-[0-9a-f]{10}$/)
 assert.match(database,/^magika_concorrencia_[0-9a-f]{10}$/)
 const run=(db,sql)=>docker(['exec','-i',container,'psql','-XAtq','-U','postgres','-d',db,'-v','ON_ERROR_STOP=1','-v','VERBOSITY=verbose','-f','-'],sql)
 const dump=(db,modo)=>hash(docker(['exec',container,'pg_dump','-U','postgres','--'+modo,db]).replace(/^\\(?:un)?restrict\b.*$/gm,''))
 const snapshot=db=>({schema:dump(db,'schema-only'),data:dump(db,'data-only')})
 const evidence={migrations:[],restauracao:false}
 const restored=database+'_restore'
 try {
  run(database,"INSERT INTO public.alunos(id,nome) VALUES ('a1500000-0000-4000-8000-000000000001','Controle sintetico etapa 15');")
  evidence.base=snapshot(database)
  docker(['exec',container,'pg_dump','-U','postgres','-Fc','-f','/tmp/etapa15-candidata.dump',database])
  const pacote=gerarPacote()
  evidence.pacote={manifesto:pacote.manifesto}
  assert.throws(()=>run(database,pacote.sql),/PACOTE OPERACIONAL BLOQUEADO/)
  assert.deepEqual(snapshot(database),evidence.base)
  evidence.pacote.guard=true
  const guardLab="DO $lab$ BEGIN IF current_database() <> '"+database+"' OR current_user <> 'postgres' OR session_user <> 'postgres' THEN RAISE EXCEPTION 'Somente laboratorio'; END IF; END $lab$;"
  assert.equal(pacote.sql.split(bloqueio).length,2)
  const copia=pacote.sql.replace(bloqueio,()=>guardLab)
  assert.throws(()=>run(database,copia.replace(/COMMIT;\s*$/, 'SELECT 1/0;\nCOMMIT;')),/22012/)
  assert.deepEqual(snapshot(database),evidence.base,'Rollback integral do pacote divergiu')
  evidence.pacote.rollbackIntegral=true
  // Ensaio de cada etapa e retomada continua independente do pacote integral.
  for(const migration of migrations){
   const step={migration,status:'iniciado',antes:snapshot(database)}
   evidence.migrations.push(step)
   const sql=readFileSync(new URL('database/migrations/'+migration+'.sql',root),'utf8')
   assert.throws(()=>run(database,sqlAtomico(sql,true)),/22012/)
   step.aposFalha=snapshot(database)
   assert.deepEqual(step.aposFalha,step.antes,'Falha alterou o checkpoint '+migration)
   step.status='rollback_verificado'
   run(database,sqlAtomico(sql))
   step.aposAplicacao=snapshot(database)
   step.status='aplicada'
   console.log('OK rollback e retomada '+migration)
  }
  docker(['exec',container,'createdb','-U','postgres','-T','template0',restored])
  docker(['exec',container,'pg_restore','-U','postgres','--exit-on-error','--clean','--if-exists','-d',restored,'/tmp/etapa15-candidata.dump'])
  evidence.restaurado=snapshot(restored)
  assert.deepEqual(evidence.restaurado,evidence.base)
  evidence.restauracao=true
  const integral=database+'_integral'
  docker(['exec',container,'createdb','-U','postgres','-T','template0',integral])
  docker(['exec',container,'pg_restore','-U','postgres','--exit-on-error','-d',integral,'/tmp/etapa15-candidata.dump'])
  const copiaIntegral=copia.replace(guardLab,()=>guardLab.replace(database,integral))
  run(integral,copiaIntegral)
  assert.deepEqual(snapshot(integral),snapshot(database),'Pacote integral divergiu da sequencia homologada')
  evidence.pacote.equivalenciaIntegral=true
  // Escritas comerciais APOS commit: jamais substituir o banco ativo pelo checkpoint.
  run(integral,readFileSync(new URL('database/tests/fixtures_concorrencia_local.sql',root),'utf8'))
  const novas=snapshot(integral)
  assert.notEqual(novas.data,evidence.base.data)
  const contagens=run(integral,"SELECT count(*) FROM public.pagamentos WHERE id IN ('66666666-6666-4666-8666-666666666601','66666666-6666-4666-8666-666666666602');")
  assert.equal(contagens,'2')
  // Recuperacao conservadora: restaurar somente em clone, manter origem e bloquear
  // substituicao quando o estado de dados divergir. Nao promete merge automatico.
  assert.deepEqual(snapshot(restored),evidence.base)
  assert.notEqual(snapshot(restored).data,novas.data)
  assert.deepEqual(snapshot(integral),novas)
  evidence.posCommit={escritasPreservadas:true,pagamentos:2,checkpointDivergente:true,substituicaoAutomaticaAutorizada:false}
  console.log('OK checkpoint em clone; escritas posteriores preservadas; substituicao bloqueada')

  console.log('OK pacote integral: guard, rollback, restauracao e equivalencia')
 } finally {
  writeFileSync(output,JSON.stringify(evidence,null,2)+'\n')
 }
}
