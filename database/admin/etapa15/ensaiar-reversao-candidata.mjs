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
 const run=(db,sql)=>docker(['exec','-i',container,'psql','-XAtq','-U','postgres','-d',db,'-v','ON_ERROR_STOP=1','-v','VERBOSITY=verbose','-f','-'],sql.replace(/\r\n/g,'\n'))
 const dump=(db,modo)=>hash(docker(['exec',container,'pg_dump','-U','postgres','--'+modo,db]).replace(/^\\(?:un)?restrict\b.*$/gm,''))
 const snapshot=db=>({schema:dump(db,'schema-only'),data:dump(db,'data-only')})
 const evidence={migrations:[],restauracao:false}
 const restored=database+'_restore'
 try {
  run(database,"INSERT INTO public.alunos(id,nome) VALUES ('a1500000-0000-4000-8000-000000000001','Controle sintetico etapa 15');")
  run(database,readFileSync(new URL('database/tests/fixtures_recuperacao_operacional_etapa15.sql',root),'utf8'))
  // Cada run abre e encerra um processo psql independente, inclusive apos COMMIT.
  const tabelas=['alunos','cursos','turmas','matriculas','pagamentos','grupos_whatsapp','periodos_acesso','operacoes_grupo_whatsapp','operacoes_criacao_grupo_whatsapp']
  const estadoOperacional=db=>Object.fromEntries(tabelas.map(t=>[t,JSON.parse(run(db,"SELECT coalesce(jsonb_agg(to_jsonb(t) ORDER BY id),'[]'::jsonb) FROM public."+t+" t;"))]))
  const baseOperacional=estadoOperacional(database)
  assert.equal(baseOperacional.operacoes_grupo_whatsapp.length,12)
  assert.equal(baseOperacional.operacoes_criacao_grupo_whatsapp.length,10)
  const compararOriginais=(db,originais)=>{
   const atual=estadoOperacional(db)
   for(const tabela of tabelas) {
    const porId=new Map(atual[tabela].map(r=>[r.id,r]))
    for(const anterior of originais[tabela]) {
     const depois=porId.get(anterior.id)
     assert.ok(depois,'Registro perdido: '+tabela+' '+anterior.id)
     // Colunas novas de migrations sao permitidas; cada coluna original deve persistir.
     assert.deepEqual(Object.fromEntries(Object.keys(anterior).map(k=>[k,depois[k]])),anterior,'Registro alterado: '+tabela+' '+anterior.id)
    }
   }
   return atual
  }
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
  assert.deepEqual(estadoOperacional(restored),baseOperacional)
  compararOriginais(database,baseOperacional)
  const integral=database+'_integral'
  docker(['exec',container,'createdb','-U','postgres','-T','template0',integral])
  docker(['exec',container,'pg_restore','-U','postgres','--exit-on-error','-d',integral,'/tmp/etapa15-candidata.dump'])
  const copiaIntegral=copia.replace(guardLab,()=>guardLab.replace(database,integral))
  run(integral,copiaIntegral)
  assert.deepEqual(snapshot(integral),snapshot(database),'Pacote integral divergiu da sequencia homologada')
  evidence.pacote.equivalenciaIntegral=true
  compararOriginais(integral,baseOperacional)
  // Escritas comerciais APOS commit: jamais substituir o banco ativo pelo checkpoint.
  run(integral,readFileSync(new URL('database/tests/fixtures_concorrencia_local.sql',root),'utf8'))
  const posCommitOperacional=compararOriginais(integral,baseOperacional)
  const novas=snapshot(integral)
  assert.notEqual(novas.data,evidence.base.data)
  const contagens=run(integral,"SELECT count(*) FROM public.pagamentos WHERE id IN ('66666666-6666-4666-8666-666666666601','66666666-6666-4666-8666-666666666602');")
  assert.equal(contagens,'2')
  // Recuperacao conservadora: restaurar somente em clone, manter origem e bloquear
  // substituicao quando o estado de dados divergir. Nao promete merge automatico.
  assert.deepEqual(snapshot(restored),evidence.base)
  assert.notEqual(snapshot(restored).data,novas.data)
  assert.deepEqual(snapshot(integral),novas)
  assert.deepEqual(estadoOperacional(integral),posCommitOperacional)
  assert.deepEqual(estadoOperacional(restored),baseOperacional)
  evidence.operacoes={criacao:10,participantes:12,tabelas:tabelas.length,conexoesIndependentes:true,originaisPreservados:true,clonePreservado:true,hashAntes:hash(JSON.stringify(baseOperacional)),hashPosCommit:hash(JSON.stringify(posCommitOperacional))}
  console.log('OK preservacao integral das 22 operacoes e nove tabelas relacionadas apos COMMIT')
  evidence.posCommit={escritasPreservadas:true,pagamentos:2,checkpointDivergente:true,substituicaoAutomaticaAutorizada:false}
  console.log('OK checkpoint em clone; escritas posteriores preservadas; substituicao bloqueada')


  // Variante de 12 etapas: ensaiar aplicacao/reversao especifica sem substituir a origem.
  const politica=gerarPacote({incluirPoliticaTentativas:true})
  assert.equal(politica.manifesto.migrations.length,12)
  assert.equal(politica.manifesto.status,'BLOQUEADO')
  const aplicar=readFileSync(new URL('database/admin/etapa15/candidata-limite-tentativas-aplicar.sql',root),'utf8')
  const reverter=readFileSync(new URL('database/admin/etapa15/candidata-limite-tentativas-reverter.sql',root),'utf8')
  const antesPolitica=snapshot(integral)
  const originaisPolitica=estadoOperacional(integral)
  assert.throws(()=>run(integral,sqlAtomico(aplicar,true)),/22012/)
  assert.deepEqual(snapshot(integral),antesPolitica)
  run(integral,sqlAtomico(aplicar))
  const depoisPolitica=snapshot(integral)
  assert.notEqual(depoisPolitica.schema,antesPolitica.schema)
  assert.equal(depoisPolitica.data,antesPolitica.data)
  assert.deepEqual(estadoOperacional(integral),originaisPolitica)
  const helper="SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='magika_private' AND p.proname='limite_tentativas_bot_unico';"
  assert.equal(run(integral,helper),'1')
  assert.throws(()=>run(integral,sqlAtomico(reverter,true)),/22012/)
  assert.deepEqual(snapshot(integral),depoisPolitica)
  run(integral,sqlAtomico(reverter))
  assert.equal(run(integral,helper),'0')
  assert.deepEqual(snapshot(integral),antesPolitica,'Reversao especifica divergiu')
  assert.deepEqual(estadoOperacional(integral),originaisPolitica)
  // O guard interno da politica aceita somente o nome descartavel _integral.
  // Usar o clone restaurado original com o nome base, sem alterar a origem:
  // criar outro clone com nome valido derivado do identificador do laboratorio.
  const bancoVariante='magika_concorrencia_'+hash(database+'_politica').slice(0,10)
  assert.notEqual(bancoVariante,database)
  docker(['exec',container,'createdb','-U','postgres','-T','template0',bancoVariante])
  try {
   docker(['exec',container,'pg_restore','-U','postgres','--exit-on-error','-d',bancoVariante,'/tmp/etapa15-candidata.dump'])
   assert.throws(()=>run(bancoVariante,politica.sql),/PACOTE OPERACIONAL BLOQUEADO/)
   assert.deepEqual(snapshot(bancoVariante),evidence.base)
   const copiaPolitica=politica.sql.replace(bloqueio,()=>guardLab.replace(database,bancoVariante))
   const falhaIntegral=sqlAtomico(copiaPolitica,true)
   assert.notEqual(falhaIntegral,copiaPolitica)
   assert.ok(falhaIntegral.endsWith('SELECT 1/0;\nCOMMIT;\n'))
   assert.throws(()=>run(bancoVariante,falhaIntegral),/22012/)
   assert.deepEqual(snapshot(bancoVariante),evidence.base)
   run(bancoVariante,copiaPolitica)
   assert.equal(run(bancoVariante,helper),'1')
   compararOriginais(bancoVariante,baseOperacional)
   run(bancoVariante,sqlAtomico(reverter))
   assert.deepEqual(snapshot(bancoVariante),snapshot(database),'Variante revertida divergiu do pacote original')
   evidence.politicaTentativas={manifesto:politica.manifesto,guard:true,rollbackIntegral:true,aplicacaoCommit:true,reversaoCommit:true,rollbackReversao:true,originaisPreservados:true,equivalenciaAposReversao:true}
  } finally {
   docker(['exec',container,'dropdb','-U','postgres',bancoVariante])
  }
  console.log('OK variante 12 etapas: aplicacao, rollback, reversao especifica e preservacao apos COMMIT')
  console.log('OK pacote integral: guard, rollback, restauracao e equivalencia')

  const composto=gerarPacote({incluirComposicaoH1:true})
  assert.equal(composto.manifesto.migrations.length,42)
  assert.equal(composto.manifesto.status,'BLOQUEADO')
  assert.equal(composto.manifesto.sha256,hash(composto.sql))
  const clonar=nome=>{
   const clone='magika_concorrencia_'+hash(database+'_'+nome).slice(0,10)
   assert.notEqual(clone,database)
   docker(['exec',container,'createdb','-U','postgres','-T','template0',clone])
   docker(['exec',container,'pg_restore','-U','postgres','--exit-on-error','-d',clone,'/tmp/etapa15-candidata.dump'])
   return clone
  }
  const atomico=clonar('h1-integral')
  const sequencial=clonar('h1-sequencial')
  const antesComposto=snapshot(atomico)
  run(atomico,'CREATE ROLE authenticator NOLOGIN NOINHERIT; CREATE ROLE supabase_auth_admin NOLOGIN NOINHERIT;')
  assert.throws(()=>run(atomico,composto.sql),/PACOTE OPERACIONAL BLOQUEADO/)
  assert.deepEqual(snapshot(atomico),antesComposto)
  const copiaComposta=composto.sql.replace(bloqueio,()=>guardLab.replace(database,atomico))
  const marco='-- database/admin/etapa15/proposta-isolamento-consultas-crm.sql'
  assert.equal(copiaComposta.split(marco).length,2)
  assert.throws(()=>run(atomico,copiaComposta.replace(marco,'SELECT 1/0;\n'+marco)),/22012/)
  assert.deepEqual(snapshot(atomico),antesComposto)
  // A falha no meio do pacote também precisa desfazer os papéis criados pelas migrations.
  assert.equal(run(atomico,"SELECT count(*) FROM pg_roles WHERE rolname IN ('magika_integracao','magika_integracao_api','magika_simulador');"),'0')
  run(atomico,copiaComposta)
  const funcoesCriacao=`SELECT jsonb_agg(jsonb_build_object('def',pg_get_functiondef(p.oid),'dono',p.proowner,
    'acl',p.proacl,'contrato',pg_get_function_arguments(p.oid),'retorno',pg_get_function_result(p.oid),
    'configuracao',p.proconfig,'definer',p.prosecdef) ORDER BY p.proname)
    FROM pg_proc p WHERE p.oid IN (
      'integracao_privada.marcar_inicio_criacao_grupo_whatsapp(uuid,uuid,uuid,uuid,uuid)'::regprocedure,
      'integracao_privada.reservar_criacao_grupo_whatsapp(uuid,uuid,integer,uuid,uuid)'::regprocedure);`
  let originaisCriacao
  for(const {path,sha256} of composto.manifesto.migrations){
   const conteudo=readFileSync(new URL(path,root),'utf8').replace(/\r\n/g,'\n')
   assert.equal(hash(conteudo),sha256,path)
   if(path.endsWith('/candidata-tentativas-criacao-h1.sql'))originaisCriacao=JSON.parse(run(sequencial,funcoesCriacao))
   run(sequencial,sqlAtomico(conteudo))
  }
  assert.equal(snapshot(atomico).schema,snapshot(sequencial).schema,'Catálogo H1 divergiu entre aplicação integral e sequencial')
  assert.equal(hash(JSON.stringify(compararOriginais(atomico,baseOperacional))),
   hash(JSON.stringify(compararOriginais(sequencial,baseOperacional))))
  assert.equal(originaisCriacao.length,2)
  // Manter o histórico adicionado pela candidata. Em laboratório, restaurar só as definições.
  const tentativaNova=run(atomico,`INSERT INTO public.operacoes_criacao_grupo_whatsapp
    (turma_id,nome_grupo,primeiro_aluno_id,primeira_matricula_id,primeiro_pagamento_id,
     status,tentativas_externas,chamada_externa_iniciada_em)
    SELECT turma_id,'Fixture escrita depois do pacote',primeiro_aluno_id,primeira_matricula_id,primeiro_pagamento_id,
      'indeterminada',1,clock_timestamp() FROM public.operacoes_criacao_grupo_whatsapp WHERE status='falha' ORDER BY id LIMIT 1 RETURNING id;`)
  assert.match(tentativaNova,/^[0-9a-f-]{36}$/)
  const posEscrita=snapshot(atomico)
  const reverterCriacao='BEGIN;\n'+originaisCriacao.map(x=>x.def+';').join('\n')+'\nCOMMIT;'
  assert.throws(()=>run(atomico,sqlAtomico(reverterCriacao,true)),/22012/)
  assert.deepEqual(snapshot(atomico),posEscrita)
  run(atomico,reverterCriacao)
  assert.deepEqual(JSON.parse(run(atomico,funcoesCriacao)),originaisCriacao)
  assert.equal(snapshot(atomico).data,posEscrita.data)
  assert.equal(run(atomico,`SELECT tentativas_externas FROM public.operacoes_criacao_grupo_whatsapp WHERE id='${tentativaNova}' AND status='indeterminada';`),'1')
  evidence.composicaoH1={manifesto:composto.manifesto,guard:true,rollbackIntermediario:true,catalogosEquivalentes:true,
   registrosOriginaisPreservados:true,reversaoCriacaoPreservaTentativasPosCommit:true}
  console.log('OK pacote H1 de 42 etapas: hashes, guard, falha intermediaria e equivalencia sequencial')
  console.log('OK reversao das definicoes de criacao preservou tentativa persistida apos COMMIT')
 } finally {
  writeFileSync(output,JSON.stringify(evidence,null,2)+'\n')
 }
}
