import assert from 'node:assert/strict'
import { createHash } from 'node:crypto'
import { readFileSync,writeFileSync } from 'node:fs'
import { migrations,sqlAtomico } from '../../tests/ensaiar_candidato_workers_etapa15.mjs'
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
 } finally {
  writeFileSync(output,JSON.stringify(evidence,null,2)+'\n')
 }
}
