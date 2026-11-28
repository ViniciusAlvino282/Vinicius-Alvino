
import assert from 'node:assert/strict'
import { fork, spawnSync } from 'node:child_process'
import { randomBytes, randomUUID } from 'node:crypto'
import { once } from 'node:events'
import { readFileSync } from 'node:fs'
import { mkdir, mkdtemp, rm } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { fileURLToPath } from 'node:url'
import { criarJournalCriacao } from '../../src/journalCriacaoGrupo.js'

const db=process.argv[2]
assert.match(db??'',/^magika_reinsercao_[a-f0-9]{8}$/)
const args=['exec','-i','magika-postgres-auditoria','psql','-XAtq','-U','postgres','-d',db,'-v','ON_ERROR_STOP=1']
const conta='491760009999@s.whatsapp.net'
const base=readFileSync(new URL('./correlacao_hibrida_criacao.sql',import.meta.url),'utf8').split('do '+String.fromCharCode(36,36),2)[1]
const turmaFixture='33333333-3333-4333-8333-333333333301'
const produtoFixture='44444444-4444-4444-8444-444444444401'
const ambiente='PRODUCAO'
const q=v=>v===null?'null':typeof v==='boolean'||typeof v==='number'?String(v):
  "'"+(typeof v==='object'?JSON.stringify(v):String(v)).replaceAll("'","''")+"'"
function sql(texto) {
  const r=spawnSync('docker',args,{encoding:'utf8',input:texto+';',timeout:15000})
  if(r.status!==0) throw new Error('PostgreSQL rejeitou o comando da fixture.')
  return r.stdout.trim()?JSON.parse(r.stdout.trim()):null
}
function montarFixture() {
  const turma=randomUUID(),produto=randomUUID()
  const clonar=(t,v,id)=>'insert into public.'+t+' select (jsonb_populate_record(null::public.'+t+
    ',to_jsonb(o) || '+q(v)+'::jsonb)).* from public.'+t+' o where id='+q(id)+';'
  sql('begin;'+clonar('turmas',{id:turma,nome:'Turma fixture de interrupcao'},turmaFixture)+
    clonar('produtos',{id:produto,turma_id:turma},produtoFixture)+
    'do '+String.fromCharCode(36,36)+base.replaceAll(turmaFixture,turma).replaceAll(produtoFixture,produto)+'commit')
  return turma
}
const rpc=new Set(['reservar_criacao_grupo_whatsapp_multipla','preparar_correlacao_criacao_whatsapp',
  'marcar_inicio_criacao_grupo_whatsapp','registrar_grupo_criado_whatsapp','confirmar_criacao_grupo_whatsapp_multipla',
  'marcar_indeterminada_criacao_grupo_whatsapp','marcar_falha_criacao_grupo_whatsapp',
  'recuperar_jid_criacao_whatsapp','reconciliar_criacao_grupo_whatsapp_multipla'])
function executarRpc(nome,params) {
  assert(rpc.has(nome))
  return sql('select to_json(public.'+nome+'('+Object.entries(params).map(([k,v])=>k+' => '+q(v)).join(',')+'))')
}
function selecionar({tabela,colunas,filtro}) {
  if(tabela==='turmas_grupos_whatsapp') {
    return sql("select json_build_object('grupo',json_build_object('id',g.id,'whatsapp_group_id',g.whatsapp_group_id))"+
      " from public.turmas_grupos_whatsapp t join public.grupos_whatsapp g on g.id=t.grupo_whatsapp_id"+
      " where t.turma_id="+q(filtro[1])+" and t.ativo and g.ativo limit 1")
  }
  assert(['operacoes_criacao_grupo_whatsapp','participantes_criacao_grupo_whatsapp'].includes(tabela))
  assert.match(colunas,/^[a-z_,]+$/)
  assert(['id','operacao_criacao_id'].includes(filtro[0]))
  const lista=tabela==='participantes_criacao_grupo_whatsapp'
  return sql('select '+(lista?"coalesce(json_agg(x),'[]')":'row_to_json(x)')+
    ' from (select '+colunas+' from public.'+tabela+' where '+filtro[0]+'='+q(filtro[1])+
    (lista?' order by ordem':'')+') x')
}
function estado(turma) {
  return sql("select coalesce(json_agg(row_to_json(x)),'[]') from ("+
    "select id,status,referencia_criacao as referencia,whatsapp_group_jid as jid,chamada_externa_iniciada_em is not null as iniciou"+
    " from public.operacoes_criacao_grupo_whatsapp where turma_id="+q(turma)+" order by created_at,id) x")
}
function contagens(turma) {
  return sql("select json_build_object('vinculos',count(*),'grupos',count(*) filter (where g.autorizado),"+
    "'periodos',coalesce(sum((select count(*) from public.periodos_acesso p where p.grupo_id=g.id)),0))"+
    " from public.turmas_grupos_whatsapp t join public.grupos_whatsapp g on g.id=t.grupo_whatsapp_id where t.turma_id="+q(turma))
}
const loader=new URL('./loader_recuperacao_hibrida.mjs',import.meta.url).href
function processo(arquivo,entrada,env,handler) {
  const p=fork(fileURLToPath(new URL('../../src/'+arquivo,import.meta.url)),entrada,{execArgv:['--import',loader],
    env:{...process.env,...env},stdio:['ignore','pipe','pipe','ipc']})
  p.stdout.resume()
  p.stderr.resume()
  const prazo=setTimeout(()=>p.kill(),15000)
  let falha,barreira
  let resolveBarreira
  const atingiu=new Promise(resolve=>{resolveBarreira=resolve})
  p.on('message',pedido=>{
    try {
      const r=handler(pedido)
      if(r?.interromper || r?.pausar) {
        barreira=r
        resolveBarreira({pid:p.pid,pedido})
        if(r.interromper) p.kill('SIGKILL')
        return
      }
      p.send(r?.semEnvelope?r.data:{data:r,error:null})
    } catch(e) {falha=e; p.kill()}
  })
  const final=once(p,'close').then(([code,signal])=>{
    clearTimeout(prazo)
    if(falha) throw falha
    return {pid:p.pid,code,signal,barreira:Boolean(barreira)}
  })
  return {final,atingiu,responder:r=>p.send(r)}
}

async function cenario(h) {
  const turma=montarFixture()
  const diretorio=await mkdtemp(join(tmpdir(),'magika-worker-hibrido-'))
  const pasta=join(diretorio,'journal'), auth=join(diretorio,'auth-ficticia')
  await Promise.all([mkdir(pasta),mkdir(auth)])
  const chave=randomBytes(32).toString('hex')
  const env={MAGIKA_TESTE_CLI:'SIM',MAGIKA_TESTE_JOURNAL:h==='H04'?'SIM':'NAO',
    WORKER_CRIACAO_MODE:'PRODUCAO',WORKER_CRIACAO_TURMA_ID:turma,WORKER_CRIACAO_MAX_PARTICIPANTES:'2',
    WORKER_CRIACAO_CONFIRMA_WHATSAPP:'SIM',WORKER_CONFIRMA_PRODUCAO:'SIM',WA_DEDICADO_CONFIRMADO:'SIM',
    WA_RECUPERACAO_CONFIRMA:'SIM',WA_CONTA_AUTORIZADA:conta,WA_AUTH_DIR:auth,WA_CRIACAO_JOURNAL_DIR:pasta,
    WA_CRIACAO_JOURNAL_HMAC:chave,SUPABASE_URL:'http://127.0.0.1:1',SUPABASE_SECRET_KEY:'fixture-local'}
  const jid=(790000000000000n+BigInt('0x'+randomBytes(5).toString('hex'))).toString()+'@g.us'
  let metadata,autorizacaoAnterior,confirmacaoAnterior,criadas=0,criacoesDuranteRecuperacao=0
  const grupos=()=>metadata?{[jid]:metadata}:{}
  function criar(p) {
    criadas++
    const participants=p.participantes.map(id=>({id}))
    participants.push({id:conta,admin:'admin'})
    metadata={id:jid,subject:p.nome,creation:1,addressingMode:'pn',participants,size:participants.length}
    return {semEnvelope:true,data:{id:jid,subject:p.nome}}
  }
  const handler=(p,ponto,recuperador=false)=>{
    if(p.tipo==='rpc') {
      if((ponto==='H01' && p.nome==='marcar_inicio_criacao_grupo_whatsapp') ||
         (ponto==='H06' && p.nome==='registrar_grupo_criado_whatsapp')) return {interromper:true}
      if(ponto==='H09' && p.nome==='marcar_inicio_criacao_grupo_whatsapp') autorizacaoAnterior=p.args
      const r=executarRpc(p.nome,p.args)

      if(ponto==='H07' && p.nome==='registrar_grupo_criado_whatsapp') {
        assert.equal(r,true)
        return {interromper:true}
      }
      if(ponto==='H08' && p.nome==='confirmar_criacao_grupo_whatsapp_multipla') {
        assert.equal(r,'confirmado')
        confirmacaoAnterior=p.args
        return {interromper:true}
      }
      return r
    }
    if(p.tipo==='select') return selecionar(p)
    if(p.tipo==='antes_journal') return ponto==='H04'?{interromper:true}:{semEnvelope:true,data:true}
    if(p.tipo==='listar') return {semEnvelope:true,data:grupos()}
    if(p.tipo==='metadata') return {semEnvelope:true,data:grupos()[p.id]}
    if(p.tipo==='criar') {
      if(recuperador) {criacoesDuranteRecuperacao++; assert.fail('Recuperacao tentou groupCreate')}
      if(ponto==='H02') return {interromper:true}
      if(ponto==='H09') return {pausar:true}
      const r=criar(p)
      return ponto==='H03'?{interromper:true}:r
    }
    assert.fail('Pedido inesperado da fixture.')
  }
  const worker=(ponto)=>processo('workerCriacaoGrupos.js',[],env,p=>handler(p,ponto))
  const recuperar=(op,extra={})=>processo('recuperarCriacaoGrupo.js',[op],{...env,...extra},p=>handler(p,null,true))
  try {
    const original=worker(h)
    let parada, pausa
    if(h==='H09') {
      pausa=await Promise.race([original.atingiu,original.final.then(()=>{throw new Error('Worker nao alcancou barreira')})])
      parada={pid:pausa.pid,barreira:true}
    } else parada=await original.final
    assert.equal(parada.barreira,true,'Worker nao alcancou barreira '+h)
    const antes=estado(turma)
    assert.equal(antes.length,1)
    const op=antes[0]
    assert.match(op.referencia,/^[0-9A-HJKMNP-TV-Z]{16}$/)
    const journal=criarJournalCriacao({diretorio:pasta,ambiente,chave})
    const salvo=await journal.ler(op.id)
    assert.equal(Boolean(salvo),['H06','H07','H08'].includes(h))
    if(salvo) assert.equal(salvo.jid,jid)
    assert.equal(op.jid,['H07','H08'].includes(h)?jid:null)
    if(h!=='H08') sql("update public.operacoes_criacao_grupo_whatsapp set lease_expires_at=clock_timestamp()-interval '1 second' where id="+q(op.id))
    const segundo=await worker(null).final
    assert.equal(segundo.code,h==='H01'||h==='H08'?0:2)
    if(h==='H09') {
      criar(pausa.pedido)

      assert.equal(executarRpc('marcar_inicio_criacao_grupo_whatsapp',autorizacaoAnterior),false)
      assert.equal(executarRpc('registrar_grupo_criado_whatsapp',{...autorizacaoAnterior,p_whatsapp_group_jid:jid}),false)
      original.responder({id:null})
      await original.final
    }

    if(h==='H03') metadata.subject='Nome alterado [MG-123456789ABCDEFG]'
    if(h==='H06') {
      const isolada=join(diretorio,'journal-divergente')
      await mkdir(isolada)
      const referencia='123456789ABCDEFG'
      await criarJournalCriacao({diretorio:isolada,ambiente,chave}).gravar({
        ...salvo,referencia,nome:'Fixture [MG-'+referencia+']'
      })
      assert.equal((await recuperar(op.id,{WA_CRIACAO_JOURNAL_DIR:isolada}).final).code,0)
      assert.equal(estado(turma)[0].jid,null)
      assert.equal(sql("select to_json(resultado) from public.investigacoes_criacao_whatsapp where operacao_id="+q(op.id)),
        'journal_divergente')

      console.log(JSON.stringify({controle:'referencia_divergente',resultado:'journal_divergente'}))
      const completa=metadata
      metadata={...metadata,participants:metadata.participants.filter(p=>p.id!==conta),size:metadata.size-1}
      assert.equal((await recuperar(op.id).final).code,0)
      assert.equal(estado(turma)[0].jid,jid)
      assert.deepEqual(contagens(turma),{vinculos:0,grupos:0,periodos:0})
      console.log(JSON.stringify({controle:'bot_ausente',jidRecuperado:true,grupos:0,periodos:0}))
      metadata=completa
    }
    if(h==='H08') assert.equal(executarRpc('confirmar_criacao_grupo_whatsapp_multipla',confirmacaoAnterior),'confirmado')
    if(h!=='H01') assert.equal((await recuperar(op.id).final).code,0)

    if(h==='H03') {
      const c=sql("select evidencias->'triagem'->'candidatos'->0 from public.investigacoes_criacao_whatsapp where operacao_id="+q(op.id))
      assert.equal(c.referencia_confere,false)
      assert.equal(c.nome_confere,false)
      assert.equal(c.participantes.presentes,2)
      console.log(JSON.stringify({controle:'grupo_renomeado_com_referencia_divergente',resultado:'indeterminada'}))
    }
    if(h==='H02') {
      const outra=montarFixture()
      const w=randomUUID()
      const r=executarRpc('reservar_criacao_grupo_whatsapp_multipla',{p_turma_id:outra,p_worker_id:w,
        p_lease_segundos:240,p_max_participantes:2})
      assert.equal(r.status,'reserva_adquirida')
      assert.equal(executarRpc('marcar_inicio_criacao_grupo_whatsapp',{p_operacao_id:r.operacao_id,p_worker_id:w,
        p_lease_token:r.lease_token}),true)
      sql("update public.operacoes_criacao_grupo_whatsapp set lease_expires_at=clock_timestamp()-interval '1 second' where id="+q(r.operacao_id))
      executarRpc('reservar_criacao_grupo_whatsapp_multipla',{p_turma_id:outra,p_worker_id:randomUUID(),
        p_lease_segundos:240,p_max_participantes:2})
      assert.equal((await recuperar(r.operacao_id).final).code,0)
      assert.equal(estado(outra)[0].status,'indeterminada')
      assert.equal(estado(outra)[0].referencia,null)
      assert.equal(sql("select to_json(evidencias->'triagem'->>'motivo') from public.investigacoes_criacao_whatsapp where operacao_id="+q(r.operacao_id)),
        'operacao_legada')
      console.log(JSON.stringify({controle:'legado_sem_referencia',resultado:'indeterminada'}))
    }
    if(['H06','H07','H08'].includes(h)) assert.equal((await recuperar(op.id).final).code,0)
    const depois=estado(turma)
    assert.equal(depois[0].referencia,op.referencia)
    const cont=contagens(turma)
    const procede=['H01','H06','H07','H08'].includes(h)
    assert.deepEqual(cont,{vinculos:procede?1:0,grupos:procede?1:0,periodos:procede?2:0})
    assert.equal(criadas,h==='H02'?0:1)
    assert.equal(criacoesDuranteRecuperacao,0)
    if(h==='H01'){
      assert.equal(op.iniciou,false)
      assert.equal(depois.length,2)
      assert.equal(depois[0].status,'falha')
      assert.notEqual(depois[1].referencia,op.referencia)
    } else {
      assert.equal(depois.length,1)
      assert.equal(depois[0].status,procede?'concluida':'indeterminada')
      assert.equal(depois[0].jid,procede?jid:null)
    }
    console.log(JSON.stringify({h,pid:parada.pid,pidReinicio:segundo.pid,journalNaParada:Boolean(salvo),antes,depois,criadas,
      criacoesDuranteRecuperacao,jidRecuperado:h==='H06'?1:0,...cont}))
  } finally {await rm(diretorio,{recursive:true,force:true})}
}

async function inclusaoFutura() {
  const a=randomUUID(),p=randomUUID()
  const g='a9000000-0000-4000-8000-000000000003'
  const inicio=new Date(Date.now()+86400000).toISOString()
  const fim=new Date(Date.now()+172800000).toISOString()
  sql("insert into public.alunos(id,nome,telefone) values("+q(a)+",'Fixture worker futuro','+491760010107');"+
    "insert into public.participacoes_grupo(aluno_id,grupo_id,status) values("+[a,g,'removido'].map(q).join(',')+");"+
    "insert into public.periodos_acesso(id,aluno_id,grupo_id,inicio_em,termina_em,status) values("+
    [p,a,g,inicio,fim,'agendado'].map(q).join(',')+")")
  const op=sql('select to_json(operacao_id) from public.solicitar_reinsercao_grupo_whatsapp('+[a,g,p,randomUUID()].map(q).join(',')+')')
  const pasta=await mkdtemp(join(tmpdir(),'magika-inclusao-futura-'))
  try {
    let reivindicacoes=0
    const env={MAGIKA_TESTE_CLI:'SIM',MAGIKA_TESTE_INCLUSAO:'SIM',WORKER_INCLUSAO_MODE:'PRODUCAO',
      WORKER_INCLUSAO_OPERACAO_ID:op,WORKER_INCLUSAO_COMPENSACOES:'NAO',WORKER_INCLUSAO_LIMIT:'1',
      WORKER_INCLUSAO_CONFIRMA_ADICAO:'SIM',WORKER_CONFIRMA_PRODUCAO:'SIM',WA_DEDICADO_CONFIRMADO:'SIM',
      WA_AUTH_DIR:pasta,SUPABASE_URL:'http://127.0.0.1:1',SUPABASE_SECRET_KEY:'fixture-local'}
    const processoInclusao=processo('workerInclusaoGrupos.js',[],env,pedido=>{
      assert.equal(pedido.tipo,'rpc','O worker tentou abrir sess?o ou consultar o WhatsApp')
      assert.equal(pedido.nome,'reivindicar_inclusao_especifica_grupo_whatsapp')
      const n=sql('select to_json(count(*)) from public.reivindicar_inclusao_especifica_grupo_whatsapp('+
        [pedido.args.p_worker_id,pedido.args.p_operacao_id,pedido.args.p_lease_segundos].map(q).join(',')+')')
      assert.equal(n,0)
      reivindicacoes++
      return []
    })
    const r=await processoInclusao.final
    assert.equal(r.code,0)
    assert.equal(reivindicacoes,1)
    const pendente=sql("select to_json(status='pendente' and mutacao_autorizada_em is null and lease_token is null "+
      "and periodo_origem_id="+q(p)+" and agendada_para="+q(inicio)+") from public.operacoes_grupo_whatsapp where id="+q(op))
    assert.equal(pendente,true)
    console.log(JSON.stringify({cenario:'R02',pid:r.pid,reivindicacoes,leases:0,inclusoesExternas:0,sessaoIniciada:false,agendada:true}))
  } finally {await rm(pasta,{recursive:true,force:true})}
}
const cenarios=['R02','H01','H02','H03','H04','H06','H07','H08','H09']
const selecionados=process.argv.slice(3)
assert(selecionados.every(h=>cenarios.includes(h)))
for (const h of selecionados.length?selecionados:cenarios) {
  if(h==='R02') await inclusaoFutura()
  else await cenario(h)
}
