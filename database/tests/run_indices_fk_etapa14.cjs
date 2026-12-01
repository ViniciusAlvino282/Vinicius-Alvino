// Microbenchmark isolado dos acessos por FK. Executar a partir da raiz do repositorio.
const {spawnSync}=require('node:child_process')
const fs=require('node:fs')
const c='magika-postgres-auditoria'
const db='magika_indice_etapa14_'+require('node:crypto').randomBytes(4).toString('hex')
function d(args,input){
 const r=spawnSync('docker',['exec','-i',c,...args],{input,encoding:'utf8',timeout:30000,maxBuffer:16*1024*1024})
 if(r.status!==0)throw Error(r.stderr||String(r.error))
 return r.stdout.trim()
}
const sql=input=>d(['psql','-XAtq','-U','postgres','-d',db,'-v','ON_ERROR_STOP=1'],input)
function explain(query){
 return JSON.parse(sql('explain (analyze,buffers,wal,format json) '+query))[0]
}
let criado = false
try{
 d(['createdb','-U','postgres',db])
 criado = true
 sql('create schema magika_private;')
 const matches=[...fs.readFileSync('database/revisoes/indices_fk_candidatos.sql','utf8').matchAll(/create index if not exists "(\w+)" on "(\w+)"\."(\w+)" \("(\w+)"\);/g)]
 if(matches.length!==18)throw Error('Lista de indices mudou')
 for(const [,_,s,t,col] of matches)sql(`create table if not exists ${s}.${t}(id bigint,payload text); alter table ${s}.${t} add column if not exists ${col} uuid;`)
 for(const [,_,s,t,col] of matches)sql(`alter table ${s}.${t} alter column ${col} set default md5((random()*10000000)::integer::text)::uuid;`)
 const tables=new Set(matches.map(([,_,s,t])=>s+'.'+t))
 for(const t of tables)sql(`insert into ${t}(id,payload) select n,repeat('x',96) from generate_series(1,100000)n; analyze ${t};`)
 for(const [,_,s,t,col] of matches){
   sql(`update ${s}.${t} set ${col}=case when id%5=0 then null else md5((id%10000)::text)::uuid end; analyze ${s}.${t};`)
 }
 const probes=()=>matches.map(([,nome,s,t,col])=>{
  const r=explain(`select 1 from ${s}.${t} where ${col}=md5('123')::uuid`)
  return {nome,plano:r.Plan['Node Type'],ms:r['Execution Time'],linhas:r.Plan['Actual Rows'],
    blocos:r.Plan['Shared Hit Blocks']+r.Plan['Shared Read Blocks']}
 })
 const writes=()=>Object.fromEntries([...tables].map(t=>{
   const r=explain(`insert into ${t}(id,payload) select n,repeat('y',96) from generate_series(100001,110000)n`)
   return [t,{ms:r['Execution Time'],wal:r.Plan['WAL Bytes']}]
 }))
 const before=probes(), baseline=Object.fromEntries([...tables].map(t=>{
   const data=sql(`begin; explain (analyze,buffers,wal,format json) insert into ${t}(id,payload) select n,repeat('y',96) from generate_series(100001,110000)n; rollback;`)
   const r=JSON.parse(data)[0]
   return [t,{ms:r['Execution Time'],wal:r.Plan['WAL Bytes']}]
 }))
 sql(fs.readFileSync('database/revisoes/indices_fk_candidatos.sql','utf8'))
 const after=probes(), indexed=writes()
 const total=x=>Object.values(x).reduce((a,b)=>a+b.wal,0)
 console.log(JSON.stringify({before,after,baseline,indexed,walSem:total(baseline),walCom:total(indexed)},null,2))
}finally{if(criado)d(['dropdb','-U','postgres',db])}
