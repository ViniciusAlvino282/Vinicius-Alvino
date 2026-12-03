import assert from 'node:assert/strict'
import { createHash,randomBytes,randomUUID } from 'node:crypto'
import { spawn,spawnSync } from 'node:child_process'
import { once } from 'node:events'
import { createInterface } from 'node:readline'
import { readFileSync } from 'node:fs'
import { mkdtemp,rm } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { isIP } from 'node:net'
import { fileURLToPath } from 'node:url'
import { Client } from 'pg'
import { validarComposicaoWorkers } from './composicao_workers_integracao.mjs'
import { verificarConcorrenciaReivindicacoes, verificarRevogacaoEmFase, verificarConcorrenciaInicioCriacao } from './concorrencia_reivindicacoes_compostas_etapa15.mjs'
import { verificarCorridaNotificacoes } from './concorrencia_notificacoes_pos_h1.mjs'
import { gerarReversaoProtecaoNotificacoes } from '../admin/etapa15/reverter-protecao-notificacoes-pos-h1.mjs'
import { verificarRestCentral } from './rest_central_operacoes_etapa15.mjs'

export async function ensaiarComposicao({container,database,connectionString}) {
 assert.match(container,/^magika-catalogo-[a-f0-9]{10}$/)
 assert.match(database,/^magika_concorrencia_[a-f0-9]{10}$/)
 const url=new URL(connectionString)
 assert.equal(url.hostname,'127.0.0.1')
 assert.equal(url.pathname,'/'+database)
 const portaBanco=Number(url.port)
 assert.ok(Number.isInteger(portaBanco)&&portaBanco>0&&portaBanco<=65535)
 const banco='magika_adaptador_'+randomBytes(4).toString('hex')
 const usuario='magika_login_auditoria_'+randomBytes(16).toString('hex')
 const senha=randomBytes(32).toString('hex')
 const administrador=randomUUID(), titular=randomUUID(), botCriacao=randomUUID()
 const exec=(args,input,diagnosticoFixture=false)=>{
  const r=spawnSync('docker',args,{input,encoding:'utf8',timeout:60000,maxBuffer:32*1024*1024})
  if(r.error||r.status!==0) {
   const detalhe=diagnosticoFixture && r.stderr?.split(/\r?\n/).find(linha=>linha.includes('ERROR:'))
     ?.replace(/[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}/gi,'[id]')
   throw Error(detalhe || 'Comando Docker de laboratorio falhou')
  }
  return r.stdout.trim()
 }
 const sql=(db,query,diagnosticoFixture=false)=>exec(['exec','-i',container,'psql','-XAtq','-U','postgres','-d',db,'-v','ON_ERROR_STOP=1','-v','VERBOSITY=terse','-f','-'],query,diagnosticoFixture)
 const bloqueios=db=>JSON.parse(sql(db,`select coalesce(json_agg(x order by tabela),'[]') from
   (select conrelid::regclass::text as tabela,pg_get_constraintdef(oid) as definicao,convalidated as validada
    from pg_constraint where conname='integracao_bloqueada') x`))
 // Identificar a origem TCP observada pelo PostgreSQL, não liberar toda a rede Docker.
 const controle=new Client({connectionString,connectionTimeoutMillis:3000,statement_timeout:3000})
 let origem
 try {
  await controle.connect()
  const {rows:[r]}=await controle.query('select host(inet_client_addr()) as origem, current_database() as banco, current_user as usuario')
  assert.equal(r.banco,database);assert.equal(r.usuario,'postgres')
  assert.ok(isIP(r.origem),'Origem TCP do laboratório não identificada')
  origem=r.origem+'/'+(isIP(r.origem)===4?32:128)
 } finally {await controle.end()}
 const original=bloqueios(database)
 assert.equal(original.length,21)
 assert.ok(original.every(x=>x.validada))
 assert.equal(exec(['port',container,'5432/tcp']),'127.0.0.1:'+portaBanco)
 let clone=false,login=false,hba=false,diretorio,autoridade
 const encerrar=async()=>{
  if(!autoridade)return
  const {processo,fim}=autoridade
  autoridade=undefined
  processo.kill()
  const limite=setTimeout(()=>processo.kill('SIGKILL'),5000)
  try {await fim} finally {clearTimeout(limite)}
 }
 const testarLogin=async(db,password)=>{
  const c=new Client({host:'127.0.0.1',port:portaBanco,database:db,user:usuario,password,connectionTimeoutMillis:3000,statement_timeout:3000})
  try {await c.connect();return (await c.query("select current_user as usuario")).rows[0].usuario}
  finally {await c.end()}
 }
 try {
  exec(['exec',container,'createdb','-U','postgres',banco]);clone=true
  const dump=exec(['exec',container,'pg_dump','-U','postgres',database])
  sql(banco,dump)
  assert.deepEqual(bloqueios(banco),original)
  assert.equal(sql(banco,'select count(*) from integracao_privada.execucoes'),'0')
  sql(banco,`begin;
   do $$ declare t record; begin
    if current_database() <> '${banco}' or (select count(*) from pg_constraint where conname='integracao_bloqueada' and convalidated)<>21 then raise exception 'Clone invalido'; end if;
    for t in select conrelid::regclass as nome from pg_constraint where conname='integracao_bloqueada' loop
      execute format('alter table %s drop constraint integracao_bloqueada',t.nome);
    end loop;
   end $$;
   insert into auth.users(id) values ('${administrador}'),('${titular}');
   insert into integracao_privada.identidades(usuario_id,papel) values ('${administrador}','administrador'),('${titular}','executor');
   insert into public.bots(id,nome,telefone,ativo,habilitado_operacao) values ('${botCriacao}','Bot isolado do simulador','+5581999900945',true,false);
   insert into public.configuracoes_bot(bot_id,limite_tentativas) values ('${botCriacao}',3) on conflict(bot_id) do update set limite_tentativas=excluded.limite_tentativas;
   commit;`)
  assert.deepEqual(bloqueios(database),original)
  // Instalar regras antes de criar login; impedir acesso por socket e a outros bancos.
  exec(['exec','-u','postgres',container,'sh','-c',
   'set -eu; f="$PGDATA/pg_hba.conf"; b="$f.$1"; test ! -e "$b"; cp "$f" "$b"; shift; { printf "%s\\n" "$@"; cat "$b"; } > "$f";', 'sh', usuario,
   'local replication '+usuario+' reject','host replication '+usuario+' all reject',
   'local all '+usuario+' reject','host '+banco+' '+usuario+' '+origem+' scram-sha-256','host all '+usuario+' all reject'])
  hba=true
  assert.equal(sql('postgres','select pg_reload_conf()'),'t')
  assert.equal(sql('postgres','select count(*) from pg_hba_file_rules where error is not null'),'0')
  sql('postgres',`begin; set local password_encryption='scram-sha-256';
   create role ${usuario} login noinherit nosuperuser nocreatedb nocreaterole noreplication nobypassrls password '${senha}';
   grant magika_simulador to ${usuario} with inherit true, set false, admin false; commit;`)
  login=true
  await new Promise(r=>setTimeout(r,300))
  assert.equal(await testarLogin(banco,senha),usuario)
  await assert.rejects(testarLogin(banco,'0'.repeat(64)),{code:'28P01'})
  await assert.rejects(testarLogin(database,senha),{code:'28000'})
  await assert.rejects(testarLogin('postgres',senha),{code:'28000'})
  const socket=spawnSync('docker',['exec',container,'psql','-XAtq','-U',usuario,'-d',banco,'-c','select 1'],{encoding:'utf8',timeout:5000})
  assert.ok(socket.status!==null&&socket.status!==0,'Login delegado aceito por socket')
  assert.equal(sql(banco,`select count(*) from pg_class c join pg_namespace n on n.oid=c.relnamespace
    where n.nspname in ('public','magika_private','integracao_privada') and c.relkind in ('r','p','v','m','f')
    and (has_table_privilege('${usuario}',c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')
      or has_any_column_privilege('${usuario}',c.oid,'SELECT,INSERT,UPDATE,REFERENCES'))`),'0')
  diretorio=await mkdtemp(join(tmpdir(),'magika-composicao-etapa15-'))
  const iniciar=async execucaoId=>{
   assert.ok(!autoridade)
   const token=randomBytes(32).toString('hex')
   const processo=spawn(process.execPath,[fileURLToPath(new URL('../../src/servidorWhatsAppSimulado.js',import.meta.url))],{stdio:['pipe','pipe','inherit'],env:{}})
   const fim=new Promise(resolve=>{
    processo.once('error',erro=>resolve({erro:erro.code||'spawn'}))
    processo.once('close',(codigo,sinal)=>resolve({codigo,sinal}))
   })
   processo.stdin.on('error',()=>{})
   autoridade={processo,fim}
   const linhas=createInterface({input:processo.stdout})
   const pronta=once(linhas,'line').then(([v])=>Number(v))
   processo.stdin.write(JSON.stringify({banco,usuario,senha,portaBanco,porta:0,execucaoId,titularId:titular,token,expiraEm:Date.now()+120000})+'\n')
   let timer
   try {
    const porta=await Promise.race([pronta,fim.then(()=>{throw Error('Simulador encerrou')}),new Promise((_,rej)=>{timer=setTimeout(()=>rej(Error('Timeout simulador')),10000)})])
    assert.ok(Number.isInteger(porta)&&porta>0&&porta<=65535)
    return {porta,token,execucao:execucaoId}
   } finally {clearTimeout(timer)}
  }
  sql(banco,`set magika.fixture_criacao_bot='${botCriacao}';\n`+readFileSync(new URL('./isolamento_cruzado_etapa15.sql',import.meta.url),'utf8'),true)
  sql(banco,readFileSync(new URL('./isolamento_academico_crm_etapa15.sql',import.meta.url),'utf8'))
  console.log('OK isolamento academico CRM em tres escopos')
  sql(banco,readFileSync(new URL('./reivindicacoes_compostas_etapa15.sql',import.meta.url),'utf8'),true)
  console.log('OK reivindicacoes compostas: 54 fronteiras, 20 negativas e titularidade do lease')
  console.log('OK Central de Operacoes: tres estados, administrador e operador, isolamento e projecao')
  console.log('OK notificacoes: teto independente de cinco e inicio recusado com vinculo revogado')
  sql(banco,`set magika.fixture_criacao_bot='${botCriacao}';\n`+readFileSync(new URL('./tentativas_criacao_compostas_etapa15.sql',import.meta.url),'utf8'),true)
  console.log('OK criacao de grupos: 18 fronteiras, marcador idempotente, lease incorreto e expiracao antes e apos inicio')
  console.log('OK reconciliacao operacional de criacao: ausencia e prova contraditoria, com tentativas esgotadas preservadas')
  const urlClone=new URL(url)
  urlClone.pathname='/'+banco
  await verificarConcorrenciaReivindicacoes(urlClone.href)
  await verificarRestCentral({container,banco,sql})
  const verificarRecuperacaoIntegral=async escopo=>{
   if(escopo!==null)assert.match(escopo,/^[0-9a-f-]{36}$/)
   await encerrar()
   const inventarioLegado=db=>JSON.parse(sql(db,`select json_build_object(
    'participacao',(select jsonb_agg(to_jsonb(o) order by id) from public.operacoes_grupo_whatsapp o where resultado->>'fixture'='legado'),
    'notificacoes',(select jsonb_agg(to_jsonb(n) order by id) from public.notificacoes n where chave_evento like 'fixture-legado-%'))`))
   const inventario=db=>escopo===null?inventarioLegado(db):JSON.parse(sql(db,`select json_build_object(
     'periodos',(select count(*) from public.periodos_acesso where execucao_integracao_id='${escopo}'),
     'operacoes_indeterminadas',(select count(*) from public.operacoes_grupo_whatsapp
       where execucao_integracao_id='${escopo}' and status='indeterminada'),
     'tentativas',(select coalesce(sum(tentativas_externas),0) from public.operacoes_criacao_grupo_whatsapp
       where execucao_integracao_id='${escopo}'),
     'efeitos_mudanca',(select count(*) from integracao_privada.efeitos_mudanca_simulada where execucao_id='${escopo}'),
     'efeitos_criacao',(select count(*) from integracao_privada.efeitos_criacao_simulada where execucao_id='${escopo}'))`))
   const estado=inventario(banco)
   if(escopo===null){assert.equal(estado.participacao.length,18);assert.equal(estado.notificacoes.length,9)}
   else for(const [campo,valor] of Object.entries(estado))assert.ok(valor>0,'Fixture sem '+campo)
   const recuperado=banco+'_recuperado'
   const dumpCompleto=db=>exec(['exec',container,'pg_dump','-U','postgres','--quote-all-identifiers',db])
   const digest=dump=>createHash('sha256').update(dump.replace(/^\\(?:un)?restrict\b.*$/gm,'')).digest('hex')
   const checkpoint=dumpCompleto(banco)
   exec(['exec',container,'createdb','-U','postgres','-T','template0',recuperado])
   try {
    sql(recuperado,checkpoint,true)
    assert.deepEqual(inventario(recuperado),estado)
    assert.equal(digest(dumpCompleto(recuperado)),digest(checkpoint))
    assert.equal(digest(dumpCompleto(banco)),digest(checkpoint))
    console.log('OK recuperacao integral pos-uso em clone: periodos, tentativas, estados, efeitos, proprietarios e ACLs preservados')
   } finally {
    sql('postgres','drop database '+recuperado+' with (force)')
   }
  }
  const escopoInterrompido=await validarComposicaoWorkers({consulta:q=>sql(banco,q),administrador,titular,diretorio,iniciar,encerrar,verificarRecuperacaoIntegral,
   configurarBot: id=>sql(banco,`update integracao_privada.execucoes set bot_criacao_id='${botCriacao}' where id='${id}'`),
   verificarInicioCriacao:cenario=>verificarConcorrenciaInicioCriacao(urlClone.href,cenario),
   verificarRevogacao:cenario=>verificarRevogacaoEmFase(urlClone.href,cenario)})
  assert.equal(sql(banco,"select id from integracao_privada.execucoes where status<>'encerrada'"),escopoInterrompido)
  sql(banco,readFileSync(new URL('./filas_legadas_indeterminadas_etapa15.sql',import.meta.url),'utf8'),true)
  console.log('OK legado: RPCs exercitadas e 27 registros sinteticos preservados apos COMMIT')
  await verificarRecuperacaoIntegral(null)
  console.log('OK legado: 27 registros e catalogo integral preservados em restauracao isolada')
  const catalogoNotificacoes=()=>sql(banco,`
   select jsonb_build_object(
    'funcoes',(select jsonb_agg(to_jsonb(p)||jsonb_build_object('definicao',pg_get_functiondef(p.oid)) order by p.oid)
      from pg_proc p where p.oid in ('public.iniciar_envio_notificacao(uuid,uuid,uuid)'::regprocedure,
       'public.reivindicar_notificacoes(integer,uuid,integer)'::regprocedure,
       'integracao_privada.reivindicar_notificacoes(integer,uuid,integer,uuid,uuid)'::regprocedure,
       'magika_private.limite_worker_vinculado(uuid,text)'::regprocedure)),
    'dependencias',(select jsonb_agg(to_jsonb(d) order by d.classid,d.objid,d.objsubid,d.refclassid,d.refobjid,d.refobjsubid,d.deptype)
      from pg_depend d where d.objid in ('public.iniciar_envio_notificacao(uuid,uuid,uuid)'::regprocedure,
      'integracao_privada.reivindicar_notificacoes(integer,uuid,integer,uuid,uuid)'::regprocedure) and d.classid='pg_proc'::regclass),
    'rls',(select to_jsonb(c) from pg_class c where c.oid='public.notificacoes'::regclass),
    'politicas',(select jsonb_agg(to_jsonb(p) order by p.oid) from pg_policy p where p.polrelid='public.notificacoes'::regclass))`)
  const catalogoH1=catalogoNotificacoes()
  sql(banco,readFileSync(new URL('../admin/etapa15/candidata-protecao-notificacoes-pos-h1.sql',import.meta.url),'utf8'),true)
  sql(banco,readFileSync(new URL('./protecao_notificacoes_pos_h1.sql',import.meta.url),'utf8'),true)
  console.log('OK protecao pos-H1: aviso obsoleto, mensagem manual, renovacao apos reserva e repeticao')
  await verificarCorridaNotificacoes(urlClone.href)
  console.log('OK concorrencia pos-H1: renovacao, leases, lock observado e resultado indeterminado')
  const registros=()=>sql(banco,"select jsonb_agg(to_jsonb(n) order by id) from public.notificacoes n")
  const aposCommit=registros()
  sql(banco,gerarReversaoProtecaoNotificacoes(),true)
  assert.equal(catalogoNotificacoes(),catalogoH1)
  assert.equal(registros(),aposCommit)
  assert.equal(sql(banco,"select to_regprocedure('magika_private.motivo_obsolescencia_notificacao(public.notificacoes)') is null"),'t')
  console.log('OK reversao seletiva: catalogo H1 e notificacoes apos COMMIT preservados')
  assert.deepEqual(bloqueios(database),original)
 } finally {
  try {await encerrar()} finally {
   try {if(diretorio)await rm(diretorio,{recursive:true,force:true})} finally {
    try {
     if(login){
      assert.equal(sql('postgres',`select count(*) from pg_stat_activity where usename='${usuario}'`),'0')
      sql('postgres','drop role '+usuario)
      assert.equal(sql('postgres',`select count(*) from pg_roles where rolname='${usuario}'`),'0')
     }
    } finally {
     try {if(clone){sql('postgres','drop database '+banco+' with (force)');assert.equal(sql('postgres',`select count(*) from pg_database where datname='${banco}'`),'0')}} finally {
      if(hba){exec(['exec','-u','postgres',container,'sh','-c','mv "$PGDATA/pg_hba.conf.$1" "$PGDATA/pg_hba.conf"','sh',usuario]);assert.equal(sql('postgres','select pg_reload_conf()'),'t');assert.equal(sql('postgres','select count(*) from pg_hba_file_rules where error is not null'),'0')}
      assert.deepEqual(bloqueios(database),original)
     }
    }
   }
  }
 }
 console.log('Composicao e limpeza concluidas em clone descartavel')
}
