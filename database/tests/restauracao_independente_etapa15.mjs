import assert from 'node:assert/strict'
import { randomBytes, createHash } from 'node:crypto'
import { spawnSync } from 'node:child_process'
import { readFileSync } from 'node:fs'
import { recursosPostgresDescartavel } from './recursos_postgres_descartavel.mjs'

// Somente clusters descartaveis. Sem portas publicadas, sem senhas exportadas.
// O dump sintetico trafega em memoria binaria, nunca por stdout dos logs.
export function verificarRestauracaoIndependente({container,database,arquivo,snapshot,dumpSchema,reconciliar}) {
 assert.match(container,/^magika-catalogo-[a-f0-9]{10}$/)
 assert.match(database,/^magika_concorrencia_[a-f0-9]{10}_hist_[a-f0-9]{8}$/)
 assert.equal(arquivo,'/tmp/'+database+'.dump')
 const destino='magika-restore-'+randomBytes(5).toString('hex')
 const docker=(args,input,binary=false)=>{
  const r=spawnSync('docker',args,{input,encoding:binary?null:'utf8',timeout:90000,maxBuffer:64*1024*1024})
  if(r.error||r.status!==0){
   const estado=/ERROR:\s+([0-9A-Z]{5}):/.exec(String(r.stderr??''))?.[1]||'indisponivel'
   throw Error('Restauracao independente: '+args[0]+' '+(args[0]==='exec'?args[3]:'')+'; SQLSTATE='+estado+'; exit='+r.status)
  }
  return r.stdout
 }
 const sql=(c,db,input)=>docker(['exec','-i',c,'psql','-XAtq','-U','postgres','-d',db,'-v','ON_ERROR_STOP=1','-v','VERBOSITY=verbose','-f','-'],input).trim()
 const hash=x=>createHash('sha256').update(x).digest('hex')
 // Exportar somente nomes e atributos nao secretos dos papeis sinteticos.
 const consultaRoles="SELECT coalesce(jsonb_agg(to_jsonb(r) ORDER BY rolname),'[]') FROM (SELECT rolname,rolsuper,rolinherit,rolcreaterole,rolcreatedb,rolcanlogin,rolreplication,rolbypassrls,rolconnlimit,rolvaliduntil,rolconfig FROM pg_roles WHERE left(rolname,3)<>'pg_' AND rolname<>'postgres') r;"
 const consultaMembros="SELECT coalesce(jsonb_agg(to_jsonb(r) ORDER BY papel,membro,origem),'[]') FROM (SELECT pg_get_userbyid(roleid) papel,pg_get_userbyid(member) membro,pg_get_userbyid(grantor) origem,admin_option,inherit_option,set_option FROM pg_auth_members WHERE left(pg_get_userbyid(roleid),3)<>'pg_' OR left(pg_get_userbyid(member),3)<>'pg_') r;"
 const roles=JSON.parse(sql(container,database,consultaRoles))
 const membros=JSON.parse(sql(container,database,consultaMembros))
 const nome=n=>{assert.match(n,/^(?:postgres|anon|authenticated|service_role|supabase_[a-z0-9_]+|authenticator|magika_[a-z0-9_]+|pg_[a-z0-9_]+)$/);return '"'+n+'"'}
 const flag=(v,s)=>v?s:'NO'+s
 const ddl=roles.map(r=>{
  assert.equal(r.rolsuper,false,'Papel sintetico nao pode ser superusuario')
  assert.equal(r.rolconfig,null,'Configuracao de papel requer tratamento explicito')
  assert.equal(r.rolvaliduntil,null,'Validade de papel requer tratamento explicito')
  return 'CREATE ROLE '+nome(r.rolname)+' '+[flag(r.rolcanlogin,'LOGIN'),flag(r.rolinherit,'INHERIT'),flag(r.rolcreaterole,'CREATEROLE'),flag(r.rolcreatedb,'CREATEDB'),flag(r.rolreplication,'REPLICATION'),flag(r.rolbypassrls,'BYPASSRLS'),'NOSUPERUSER','CONNECTION LIMIT '+Number(r.rolconnlimit)].join(' ')+';'
 })
 // Conceder primeiro memberships que permitem delegacao; repetir ate resolver dependencias.
 const grant=m=>'GRANT '+nome(m.papel)+' TO '+nome(m.membro)+' WITH ADMIN '+m.admin_option+', INHERIT '+m.inherit_option+', SET '+m.set_option+' GRANTED BY '+nome(m.origem)+';'
 const origemRoles=hash(JSON.stringify(roles)),origemMembros=hash(JSON.stringify(membros))
 const recursos=recursosPostgresDescartavel(docker,destino)
 try {
  recursos.iniciar(['--network','none'])
  for(let i=0;;i++){
   try{docker(['exec',destino,'pg_isready','-h','127.0.0.1','-U','postgres']);break}
   catch(e){if(i===60)throw e;Atomics.wait(new Int32Array(new SharedArrayBuffer(4)),0,0,250)}
  }
  sql(destino,'postgres',ddl.join('\n'))
  let pendentes=membros.slice()
  while(pendentes.length){
   const falhas=[]
   for(const m of pendentes){
    try{sql(destino,'postgres',grant(m))}catch{falhas.push(m)}
   }
   assert.ok(falhas.length<pendentes.length,'Dependencias de membership nao restauradas')
   pendentes=falhas
  }
  assert.ok(hash(JSON.stringify(JSON.parse(sql(destino,'postgres',consultaRoles))))===origemRoles,'Atributos de papeis divergentes')
  assert.ok(hash(JSON.stringify(JSON.parse(sql(destino,'postgres',consultaMembros))))===origemMembros,'Memberships divergentes')
  docker(['exec',destino,'createdb','-U','postgres','-T','template0',database])
  const dump=docker(['exec',container,'cat',arquivo],undefined,true)
  assert.ok(Buffer.isBuffer(dump)&&dump.subarray(0,5).toString()==='PGDMP','Backup invalido')
  try{docker(['exec','-i',destino,'pg_restore','-U','postgres','--exit-on-error','-d',database],dump,true)}
  finally{dump.fill(0)}
  const antes=snapshot(database)
  const tabelas=['public.alunos','public.notificacoes','magika_private.tentativas_notificacao','magika_private.evidencias_notificacao','magika_private.investigacoes_notificacao','magika_private.decisoes_notificacao','magika_private.auditoria_recuperacao_journal_notificacao','magika_private.chaves_recuperacao_journal_notificacao']
  const depois=tabelas.map(t=>sql(destino,database,"SELECT count(*)::text || chr(58) || encode(sha256(convert_to(coalesce(jsonb_agg(to_jsonb(x) ORDER BY to_jsonb(x))::text,'[]'),'UTF8')),'hex') FROM "+t+" x;"))
  assert.ok(depois.every((v,i)=>v===antes[i]),'Dados divergentes em cluster independente')
  const schema=hash(docker(['exec',destino,'pg_dump','-U','postgres','--schema-only','--quote-all-identifiers',database]).replace(/^\\(?:un)?restrict\b.*$/gm,''))
  assert.ok(schema===dumpSchema(database),'Catalogo divergente em cluster independente')
  console.log('OK C2: cluster independente, papeis, memberships, oito tabelas e catalogo restaurados')
  sql(destino,database,readFileSync(new URL('./custodia_restaurada_etapa15.sql',import.meta.url),'utf8'))
  console.log('OK C2: replay com duas vigencias restauradas e negativas de autorizacao')
  const apos=tabelas.map(t=>sql(destino,database,"SELECT count(*)::text || chr(58) || encode(sha256(convert_to(coalesce(jsonb_agg(to_jsonb(x) ORDER BY to_jsonb(x))::text,'[]'),'UTF8')),'hex') FROM "+t+" x;"))
  assert.ok(apos.every((v,i)=>v===antes[i]),'Teste funcional alterou historico restaurado')
  reconciliar(input=>sql(destino,database,input))
 } finally {
  recursos.limpar()
 }
}
