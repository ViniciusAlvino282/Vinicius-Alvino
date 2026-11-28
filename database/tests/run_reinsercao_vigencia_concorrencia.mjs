
import assert from 'node:assert/strict'
import { spawn, spawnSync } from 'node:child_process'
import { randomUUID } from 'node:crypto'
import { once } from 'node:events'
import { createInterface } from 'node:readline'
import { setTimeout as pause } from 'node:timers/promises'

const db=process.argv[2]
assert.match(db??'',/^magika_reinsercao_[a-f0-9]{8}$/)
const args=['exec','-i','magika-postgres-auditoria','psql','-XAtq','-U','postgres','-d',db,'-v','ON_ERROR_STOP=1']
const aluno=randomUUID()
const grupo='a9000000-0000-4000-8000-000000000003'
const periodo=randomUUID()
const chave=randomUUID()
const q=valor=>"'"+valor+"'"
const fixture=spawnSync('docker',args,{encoding:'utf8',input:[
  'begin',
  "insert into public.alunos(id,nome,telefone) values("+q(aluno)+",'Fixture concorrencia','+491760010104')",
  "insert into public.participacoes_grupo(aluno_id,grupo_id,status) values("+[aluno,grupo,'removido'].map(q).join(',')+")",
  "insert into public.periodos_acesso(id,aluno_id,grupo_id,inicio_em,termina_em,status) values("+
    [periodo,aluno,grupo].map(q).join(',')+",now()-interval '1 day',now()+interval '1 day','ativo')",
  'select operacao_id from public.solicitar_reinsercao_grupo_whatsapp('+[aluno,grupo,periodo,chave].map(q).join(',')+')',
  'commit',''
].join(';')})
assert.equal(fixture.status,0,fixture.stderr)
const op=fixture.stdout.trim()
assert.match(op,/^[a-f0-9-]{36}$/)

function conectar() {
  const p=spawn('docker',args,{stdio:['pipe','pipe','inherit']})
  const linhas=createInterface({input:p.stdout})[Symbol.asyncIterator]()
  const fim=once(p,'close')
  return {
    async sql(texto) {
      p.stdin.write(texto+';'+String.fromCharCode(10))
      const linha=await linhas.next()
      assert.equal(linha.done,false)
      return linha.value
    },
    async encerrar() { p.stdin.end(); await fim }
  }
}

const a=conectar(),b=conectar()
const reivindicar=()=> 'select count(*) from public.reivindicar_inclusao_especifica_grupo_whatsapp('+[randomUUID(),op].map(q).join(',')+',240)'

async function disputar(pidA,pidB,operacao) {
  const rival=b.sql(operacao)
  let espera
  try {
    for (let i=0;i<100;i++) {
      espera=await a.sql("select coalesce(wait_event,'') from pg_stat_activity where pid="+pidB+
        ' and '+pidA+'=any(pg_blocking_pids('+pidB+')) union all select '+q('')+' limit 1')
      if(espera==='advisory') break
      await pause(20)
    }
  } finally { await a.sql("commit; select 'commit'") }
  const segundo=await rival
  return {espera,segundo}
}
try {
  const [pidA,pidB]=await Promise.all([a.sql('select pg_backend_pid()'),b.sql('select pg_backend_pid()')])
  assert.notEqual(pidA,pidB)
  assert.equal(await a.sql('begin; '+reivindicar()),'1')
  const {espera,segundo}=await disputar(pidA,pidB,reivindicar())
  assert.equal(espera,'advisory')
  assert.equal(segundo,'0')
  const estado=JSON.parse(await a.sql("select json_build_object('status',status,'tentativas',tentativas,'periodos',"+
    "(select count(*) from public.periodos_acesso where aluno_id=o.aluno_id and grupo_id=o.grupo_id),"+
    "'inicio_externo',mutacao_inicio_em is not null) from public.operacoes_grupo_whatsapp o where id="+q(op)))
  assert.deepEqual(estado,{status:'processando',tentativas:1,periodos:1,inicio_externo:false})

  console.log(JSON.stringify({cenario:'R26',pidA,pidB,espera,primeiro:1,segundo:0,estado}))

  const alunoR=randomUUID(),rem=randomUUID(),workerR=randomUUID(),periodoR=randomUUID()
  const delimitador=String.fromCharCode(36,36)
  const pn='491760010106@s.whatsapp.net'
  const iniciar='do '+delimitador+' declare c record; begin select * into strict c from public.reivindicar_remocao_especifica_grupo_whatsapp('+
    [workerR,rem].map(q).join(',')+',180); if public.transicionar_mutacao_whatsapp('+[rem,workerR].map(q).join(',')+
    ",c.lease_token,'autorizar',"+q(pn)+") is distinct from true or public.transicionar_mutacao_whatsapp("+
    [rem,workerR].map(q).join(',')+",c.lease_token,'iniciar',"+q(pn)+") is distinct from true then raise exception 'Remocao nao iniciou'; end if; end "+delimitador
  const fixtureR=[
    "insert into public.alunos(id,nome,telefone) values("+q(alunoR)+",'Fixture concorrencia remocao','+491760010106')",
    "insert into public.participacoes_grupo(aluno_id,grupo_id,status) values("+[alunoR,grupo,'remocao_pendente'].map(q).join(',')+")",
    "insert into public.operacoes_grupo_whatsapp(id,aluno_id,grupo_id,acao,status) values("+[rem,alunoR,grupo,'remover','pendente'].map(q).join(',')+")"
  ]
  const r=spawnSync('docker',args,{encoding:'utf8',input:fixtureR.join(';')+';'})
  assert.equal(r.status,0,r.stderr)
  assert.equal(await a.sql('begin; '+iniciar+'; insert into public.periodos_acesso(id,aluno_id,grupo_id,inicio_em,termina_em,status) values('+
    [periodoR,alunoR,grupo].map(q).join(',')+",now()-interval '1 day',now()+interval '1 day','ativo'); select 'iniciada'"),'iniciada')
  const solicitar='do '+delimitador+' begin perform public.solicitar_reinsercao_grupo_whatsapp('+
    [alunoR,grupo,periodoR,randomUUID()].map(q).join(',')+"); raise exception 'Reinsercao indevida'; exception when raise_exception then "+
    "if sqlerrm not like 'Existe remo%o em processamento%' then raise; end if; end "+delimitador+"; select 'reinsercao_bloqueada'"
  const r27=await disputar(pidA,pidB,solicitar)
  assert.deepEqual(r27,{espera:'advisory',segundo:'reinsercao_bloqueada'})
  assert.equal(await a.sql("select count(*) from public.operacoes_grupo_whatsapp where aluno_id="+q(alunoR)+" and acao='adicionar'"),'0')
  console.log(JSON.stringify({cenario:'R27',pidA,pidB,...r27,inclusoes:0}))

} finally { await Promise.all([a.encerrar(),b.encerrar()]) }
