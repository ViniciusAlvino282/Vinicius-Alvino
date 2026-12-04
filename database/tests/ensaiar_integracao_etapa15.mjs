import assert from 'node:assert/strict'
import { randomUUID } from 'node:crypto'
import { readFileSync } from 'node:fs'
import { spawnSync } from 'node:child_process'
import { migrations,sqlAtomico } from './ensaiar_candidato_workers_etapa15.mjs'
import { verificarContratosIntegracao,auditarPapeisIntegracao } from './contratos_integracao_etapa15.mjs'
import { migrationsIntegracao,isolamentoCrm,isolamentoConsultas } from './trilha_integracao_etapa15.mjs'
import { etapasAdministrativas } from '../admin/etapa15/gerar-candidato-operacoes-administrativas.mjs'
const root=new URL('../../',import.meta.url)
const ler=p=>readFileSync(new URL(p,root),'utf8')
export async function ensaiarIntegracao({client,psql,container,database,connectionString,modo}){
 assert.match(container,/^magika-catalogo-[a-f0-9]{10}$/)
 assert.match(database,/^magika_concorrencia_[a-f0-9]{10}$/)
 assert.ok(['integracao-identidade','integracao-revogacao','integracao-contratos','integracao-composicao','integracao-appsmith-runtime','integracao-operacoes-administrativas','integracao-whatsapp-lab'].includes(modo))
 const whatsappLab=modo==='integracao-whatsapp-lab'
 const aplicar=path=>{console.log('INICIO '+path);psql(sqlAtomico(ler(path)));console.log('OK '+path)}
 for(const nome of migrations) aplicar('database/migrations/'+nome+'.sql')
 // Papéis sintéticos do Auth, ausentes da reconstrução original do catálogo.
 await client.query('CREATE ROLE authenticator NOLOGIN NOINHERIT; CREATE ROLE supabase_auth_admin NOLOGIN NOINHERIT')
 aplicar(migrationsIntegracao[0])
 // A proposta ja possui BEGIN/COMMIT e comentarios iniciais.
 psql(ler(isolamentoCrm))
 if(modo==='integracao-identidade'){
  psql(ler('database/tests/isolamento_jwt_crm_integracao_etapa15.sql'))
  await auditarPapeisIntegracao(client)
  psql(ler('database/tests/autorizacao_integracao_catalogo_etapa15.sql'))
  psql(ler('database/tests/rpc_administrativas_negativas_etapa15.sql'))
  psql(ler('database/tests/validar_sessoes_revogadas_etapa15.sql'))
  // Revisao independente ja versionada. A referencia H1 permanece intacta.
  psql(ler('database/revisoes/crm_atualizar_usuario_acesso_revalidacao.sql'))
  const ids=Array.from({length:3},()=>randomUUID())
  await client.query('insert into auth.users(id) select unnest($1::uuid[])',[ids])
  await client.query(`insert into magika_private.usuarios_perfis(usuario_id,perfil,ativo)
   values($1,'operador',true),($2,'administrador',true),($3,'operador',true)`,ids)
  const condicional=spawnSync(process.execPath,['--test','test/concorrenciaAdministrativaEtapa14.test.js'],{
   stdio:'inherit',timeout:35000,
   env:{...process.env,MAGIKA_CONCORRENCIA_DATABASE_URL:connectionString,MAGIKA_CONCORRENCIA_DESCARTAVEL:'SIM',
    MAGIKA_FIXTURE_ADMIN_A:ids[0],MAGIKA_FIXTURE_ADMIN_B:ids[1],MAGIKA_FIXTURE_OPERADOR:ids[2]}
  })
  if(condicional.error)throw condicional.error
  assert.equal(condicional.status,0,'Regressao condicional administrativa falhou')
  return
 }
 if(modo==='integracao-revogacao'){
  const r=spawnSync(process.execPath,['database/tests/run_autorizacao_integracao_concorrencia.mjs',database,container],{stdio:'inherit',timeout:90000})
  if(r.error) throw r.error
  assert.equal(r.status,0)
  return
 }
 for(const path of migrationsIntegracao.slice(1)) aplicar(path)
 console.log('INICIO proposta-isolamento-consultas-crm.sql')
 psql(ler(isolamentoConsultas))
 console.log('OK proposta-isolamento-consultas-crm.sql')
 if(!whatsappLab){
  await verificarContratosIntegracao(client)
  await auditarPapeisIntegracao(client)
  psql(ler('database/tests/isolamento_jwt_crm_integracao_etapa15.sql'))
 }
 if(modo==='integracao-appsmith-runtime'||whatsappLab){
  aplicar('database/migrations/20261204090000_lote_tecnico_criacao_grupo.sql')
 }
 if(modo==='integracao-appsmith-runtime'){
  psql(ler('database/tests/lote_capacidade_grupo_local.sql'))
  console.log('OK lote técnico, inclusões remanescentes e consulta administrativa de capacidade')
 }
 if(modo==='integracao-appsmith-runtime'||modo==='integracao-operacoes-administrativas'||whatsappLab){
  const administrativo=modo==='integracao-operacoes-administrativas'||whatsappLab
  for(const nome of ['identidade-worker','identidade-escopo-composto','tentativas-criacao-h1','rpc-workers-operacionais']) {
   aplicar('database/admin/etapa15/candidata-'+nome+'.sql')
  }
  psql(ler('database/admin/etapa15/candidata-consulta-tentativas-esgotadas.sql'))
  aplicar('database/admin/etapa15/candidata-protecao-notificacoes-pos-h1.sql')
  aplicar('database/admin/etapa15/candidata-tentativas-notificacao-pos-h1.sql')
  aplicar('database/admin/etapa15/candidata-reserva-notificacao-pos-h1.sql')
  aplicar('database/admin/etapa15/candidata-evidencias-notificacao-pos-h1.sql')
  aplicar('database/admin/etapa15/candidata-registro-evidencias-notificacao-pos-h1.sql')
  if(!administrativo)psql(ler('database/tests/evidencias_notificacao_etapa15.sql'))
  aplicar('database/admin/etapa15/candidata-recuperacao-journal-notificacao.sql')
  if(!administrativo)psql(ler('database/tests/recuperacao_journal_notificacao_etapa15.sql'))
  aplicar('database/admin/etapa15/candidata-consultas-indeterminadas-notificacao.sql')
  if(!administrativo)psql(ler('database/tests/consultas_indeterminadas_notificacao_etapa15.sql'))
  aplicar('database/admin/etapa15/candidata-controles-journal-notificacao.sql')
  aplicar('database/admin/etapa15/candidata-custodia-journal-notificacao.sql')
  aplicar('database/migrations/20261204100000_comunicados_whatsapp_por_turma.sql')
  if(!administrativo){
   psql(ler('database/tests/custodia_journal_notificacao_etapa15.sql'))
   const { verificarConcorrenciaJournal } = await import('./concorrencia_journal_notificacao_etapa15.mjs')
   await verificarConcorrenciaJournal(client, connectionString)
   const {verificarBackupHistorico}=await import('./backup_historico_etapa15.mjs')
   verificarBackupHistorico({container,database,psql})
  }
  if(administrativo)for(const etapa of etapasAdministrativas)psql(ler('database/admin/etapa15/'+etapa))
  const {prepararBackendAppsmithH1}=await import('./backend_appsmith_h1_etapa15.mjs')
  await prepararBackendAppsmithH1({container,database,psql,client,connectionString,administrativo,whatsappLab})
  return
 }
 if(modo==='integracao-composicao'){
  const {ensaiarComposicao}=await import('./ensaiar_composicao_etapa15.mjs')
  const base='database/admin/etapa15/'
  const identidade=ler(base+'candidata-identidade-worker.sql')
  const candidata=ler(base+'candidata-identidade-escopo-composto.sql')
  const criacao=ler(base+'candidata-tentativas-criacao-h1.sql')
  const assinaturas=[
   'integracao_privada.reivindicar_inclusao_especifica(uuid,uuid,integer,uuid,uuid)',
   'integracao_privada.reivindicar_remocao_especifica(uuid,uuid,integer,uuid,uuid)',
   'public.reivindicar_operacoes_grupo_whatsapp(uuid,integer,integer)',
   'public.reivindicar_remocoes_grupo_whatsapp(uuid,integer,integer)',
   'public.transicionar_mutacao_whatsapp(uuid,uuid,uuid,text,text)',
   'public.reivindicar_notificacoes(integer,uuid,integer)',
   'public.iniciar_envio_notificacao(uuid,uuid,uuid)',
   'public.marcar_notificacao_com_falha(uuid,text,integer,uuid,uuid)',
   'public.marcar_notificacao_enviada(uuid,text,uuid,uuid)',
   'public.marcar_notificacao_indeterminada(uuid,text,uuid,uuid)'
  ]
  const assinaturasNotificacao=assinaturas.slice(-5).join(',')
  const assinaturasCriacao=[
   'integracao_privada.marcar_inicio_criacao_grupo_whatsapp(uuid,uuid,uuid,uuid,uuid)',
   'integracao_privada.reservar_criacao_grupo_whatsapp(uuid,uuid,integer,uuid,uuid)'
  ]
  const capturar=async(alvos=assinaturas)=>{
   const {rows}=await client.query(`select p.oid::regprocedure::text as assinatura,pg_get_functiondef(p.oid) as ddl,p.proacl::text as acl,p.proowner,p.prosecdef,p.proconfig from pg_proc p where p.oid=any($1::regprocedure[]) order by p.oid`,[alvos])
   assert.equal(rows.length,alvos.length)
   return rows
  }
  const antes=await capturar()
  const verificarReversao=async()=>{
   assert.deepEqual(await capturar(),antes)
   const {rows:[estado]}=await client.query(`select
     to_regprocedure('magika_private.limite_worker_vinculado(uuid,text)') is null as sem_funcao,
     not exists(select 1 from pg_attribute where attrelid='integracao_privada.execucoes'::regclass
       and attname='limite_tentativas_participacao' and not attisdropped) as sem_coluna`)
   assert.deepEqual(estado,{sem_funcao:true,sem_coluna:true})
  }
  const rollback=sql=>psql(sqlAtomico(sql).replace(/COMMIT;\s*$/,'ROLLBACK;'))
  rollback(identidade)
  assert.equal((await client.query("select to_regclass('magika_private.vinculos_workers_operacionais') as vinculos")).rows[0].vinculos,null)
  psql(identidade)
  try {
   rollback(candidata)
   await verificarReversao()
   console.log('OK rollback transacional da identidade e das reivindicacoes compostas')
   psql(candidata)
   try {
    const depois=await capturar()
    for(let i=0;i<antes.length;i++){
     const {ddl:original,prosecdef:eraDefiner,...contrato}=antes[i]
     const {ddl:novo,prosecdef:definer,...efetivo}=depois[i]
     const notificacao=assinaturasNotificacao.includes('public.'+contrato.assinatura)
     if(notificacao){
      const {acl:aclAnterior,...restoAnterior}=contrato
      const {acl:aclNova,...restoNovo}=efetivo
      assert.deepEqual(restoNovo,restoAnterior)
      assert.notEqual(aclNova,aclAnterior)
      const {rows:[acl]}=await client.query(`select has_function_privilege('authenticated',$1,'EXECUTE') as dedicado,
        has_function_privilege('service_role',$1,'EXECUTE') as servico,
        has_function_privilege('anon',$1,'EXECUTE') as anon`,['public.'+contrato.assinatura])
      assert.deepEqual(acl,{dedicado:true,servico:false,anon:false})
     } else {
      assert.deepEqual(efetivo,contrato)
     }

     assert.equal(definer,notificacao||eraDefiner)
     assert.notEqual(novo,original)
     assert.ok(novo.includes('limite_worker_vinculado'))
     assert.ok(novo.includes('execucao_integracao_id')||novo.includes('integracao_privada.reivindicar_notificacoes('))
    }
    await verificarContratosIntegracao(client)
    await auditarPapeisIntegracao(client)
    console.log('OK candidato composto: dez definicoes, proprietarios, ACL e contratos')
    psql(ler(base+'candidata-consulta-tentativas-esgotadas.sql'))
    try {
     const antesCriacao=await capturar(assinaturasCriacao)
     const backfill=sqlAtomico(criacao)
       .replace(/^BEGIN;\s*/i,'')
       .replace(/COMMIT;\s*$/i,'')
     psql(['BEGIN;',ler('database/tests/historico_criacao_etapa15.sql'),backfill,
       ler('database/tests/verificar_historico_criacao_etapa15.sql'),'ROLLBACK;'].join('\n'))
     console.log('OK backfill historico: inicio, recibo de ausencia, reserva e consulta inconclusiva')
     rollback(criacao)
     assert.deepEqual(await capturar(assinaturasCriacao),antesCriacao)
     psql(criacao)
     const rpcsOperacionais=ler(base+'candidata-rpc-workers-operacionais.sql')
     const revogacoes=/REVOKE EXECUTE ON FUNCTION\s+([\s\S]+?)\s+FROM PUBLIC,anon,authenticated,service_role;/.exec(rpcsOperacionais)
     assert.ok(revogacoes)
     psql(rpcsOperacionais)
     try {
      // O dump do banco com os candidatos aplicados alimenta o clone funcional.
      await ensaiarComposicao({container,database,connectionString})
     } finally {
      // As escritas funcionais ficam no clone. Este banco nunca recebe tentativas após a aplicação.
      psql('GRANT EXECUTE ON FUNCTION '+revogacoes[1]+' TO service_role;')
      psql('DROP FUNCTION public.consultar_recuperacao_criacao_worker(uuid,uuid); DROP FUNCTION public.executar_rpc_worker_operacional(text,jsonb,uuid); DROP TABLE magika_private.titulares_operacionais;')
      psql('BEGIN;\n'+antesCriacao.map(x=>x.ddl+';').join('\n')+'\nDROP FUNCTION magika_private.limite_tentativas_criacao(uuid,uuid,uuid);\nALTER TABLE public.operacoes_criacao_grupo_whatsapp DROP COLUMN tentativas_externas;\nALTER TABLE integracao_privada.execucoes DROP COLUMN bot_criacao_id;\nCOMMIT;')
      assert.deepEqual(await capturar(assinaturasCriacao),antesCriacao)
      console.log('OK rollback e reversao apos COMMIT do marcador e da reserva de criacao')
     }
    } finally {
     psql('BEGIN; DROP FUNCTION public.crm_listar_tentativas_esgotadas(integer); DROP FUNCTION magika_private.crm_listar_tentativas_esgotadas(integer); COMMIT;')
    }
   } finally {
    psql('BEGIN;\n'+antes.map(x=>x.ddl+';').join('\n')+'\nREVOKE EXECUTE ON FUNCTION '+assinaturasNotificacao+' FROM authenticated;\nGRANT EXECUTE ON FUNCTION '+assinaturasNotificacao+' TO service_role;\nDROP FUNCTION public.consultar_grupo_turma_worker(uuid,uuid);\nDROP FUNCTION public.consultar_correlacao_criacao_worker(uuid,uuid,uuid);\nDROP FUNCTION public.consultar_operacao_participacao_worker(uuid,uuid,uuid,text);\nDROP FUNCTION magika_private.limite_worker_vinculado(uuid,text);\nALTER TABLE integracao_privada.execucoes DROP COLUMN limite_tentativas_participacao;\nCOMMIT;')
    await verificarReversao()
    console.log('OK reversao das dez definicoes apos COMMIT')
   }
  } finally {
   psql('BEGIN; DROP FUNCTION public.verificar_worker_operacional(uuid,uuid,uuid,text); DROP FUNCTION magika_private.validar_vinculo_worker_operacional(uuid,uuid,uuid,text); DROP TABLE magika_private.vinculos_workers_operacionais; COMMIT;')
  }
 }
 console.log('Contratos de integração e isolamento verificados no laboratório; sem autorização de implantação.')
}
