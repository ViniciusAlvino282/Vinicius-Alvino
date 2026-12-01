
import assert from 'node:assert/strict'
import { spawn, spawnSync } from 'node:child_process'
import { once } from 'node:events'
import { createInterface } from 'node:readline'
import { randomUUID } from 'node:crypto'
import { setTimeout as pause } from 'node:timers/promises'

const db=process.argv[2]
const container=process.argv[3]||'magika-postgres-auditoria'
if(process.argv[3]) {
  assert.match(container,/^magika-catalogo-[a-f0-9]{10}$/)
  assert.match(db??'',/^magika_concorrencia_[a-f0-9]{10}$/)
} else assert.match(db??'',/^magika_auth_[a-f0-9]{8}$/)
const args=['exec','-i',container,'psql','-XAtq','-U','postgres','-d',db,'-v','ON_ERROR_STOP=1']
const admin=randomUUID()
const executor=randomUUID()
const execucao=randomUUID()
const q=v=>"'"+v+"'"
function executar(input) {
  const r=spawnSync('docker',args,{input,encoding:'utf8',timeout:10000})
  assert.equal(r.status,0,r.stderr)
  return r.stdout.trim()
}
const snapshot=()=>executar("select json_build_object('alunos',(select md5(coalesce(string_agg(to_jsonb(a)::text,'' order by id),'')) from public.alunos a),"+
  "'pagamentos',(select md5(coalesce(string_agg(to_jsonb(p)::text,'' order by id),'')) from public.pagamentos p),"+
  "'operacoes',(select md5(coalesce(string_agg(to_jsonb(o)::text,'' order by id),'')) from public.operacoes_grupo_whatsapp o));")
const antes=snapshot()
executar('begin; insert into auth.users(id) values('+q(admin)+'),('+q(executor)+');'+
  "insert into integracao_privada.identidades(usuario_id,papel) values("+q(admin)+",'administrador'),("+q(executor)+",'executor');"+
  "insert into integracao_privada.execucoes(id,nome,status,criada_por) values("+
  [execucao,'Fixture concorrencia ACL','ativa',admin].map(q).join(',')+');'+
  "insert into integracao_privada.autorizacoes(execucao_id,usuario_id,autorizada_por,valida_ate) values("+
  [execucao,executor,admin].map(q).join(',')+",clock_timestamp()+interval '1 hour'); commit;")

function conectar() {
  const p=spawn('docker',args,{stdio:['pipe','pipe','inherit']})
  const linhas=createInterface({input:p.stdout})[Symbol.asyncIterator]()
  const fim=once(p,'close')
  return {
    async sql(texto) {
      p.stdin.write(texto+';'+String.fromCharCode(10))
      const l=await linhas.next()
      assert.equal(l.done,false)
      return l.value
    },
    async encerrar(){p.stdin.end();await fim}
  }
}
const contexto=(u)=>"begin; set local role magika_integracao; set local request.jwt.claims="+
  q(JSON.stringify({sub:u,role:'magika_integracao'}))+'; '
const verificar='select public.verificar_execucao_integracao('+q(execucao)+')'
const revogar='select public.revogar_executor_integracao('+[execucao,executor,'fixture'].map(q).join(',')+')'
const delim=String.fromCharCode(36,36)
const recusa='do '+delim+' begin perform public.verificar_execucao_integracao('+q(execucao)+
  "); raise exception 'Escopo revogado foi aceito'; exception when insufficient_privilege then null; end "+
  delim+"; select 'bloqueada'"
const a=conectar(), b=conectar()
try {
  const [pidA,pidB]=await Promise.all([a.sql('select pg_backend_pid()'),b.sql('select pg_backend_pid()')])
  assert.notEqual(pidA,pidB)
  assert.equal(await a.sql(contexto(executor)+verificar),'t')
  const pendente=b.sql(contexto(admin)+revogar)
  let observado=false
  try {
    for(let i=0;i<80;i++){
      observado=(await a.sql('select '+pidA+'=any(pg_blocking_pids('+pidB+'))'))==='t'
      if(observado) break
      await pause(25)
    }
  } finally { await a.sql("commit; select 'commit'") }
  assert.equal(observado,true)
  assert.equal(await pendente,'t')
  await b.sql("commit; select 'commit'")
  assert.equal(await a.sql(contexto(executor)+recusa),'bloqueada')
  await a.sql("rollback; select 'rollback'")
  assert.equal(snapshot(),antes)
  console.log(JSON.stringify({pidA,pidB,bloqueador:pidA,autorizacaoInicial:true,revogacao:true,mesmasClaimsBloqueadas:true,
    controlesOperacionaisInalterados:true}))
} finally {await Promise.all([a.encerrar(),b.encerrar()])}
