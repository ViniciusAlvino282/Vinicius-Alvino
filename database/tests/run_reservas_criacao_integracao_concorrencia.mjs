import assert from 'node:assert/strict'
import { spawn, spawnSync } from 'node:child_process'
import { randomUUID } from 'node:crypto'
import { once } from 'node:events'
import { createInterface } from 'node:readline'
import { setTimeout as aguardar } from 'node:timers/promises'

const banco = process.argv[2]
assert.match(banco ?? '', /^magika_criacao_[a-f0-9]{8}$/)
const args = ['exec', '-i', 'magika-postgres-auditoria', 'psql', '-XAtq', '-U', 'postgres', '-d', banco, '-v', 'ON_ERROR_STOP=1']
const tabelas = ['alunos','cursos','turmas','produtos','matriculas','pagamentos',
  'operacoes_criacao_grupo_whatsapp','participantes_criacao_grupo_whatsapp']
const [admin, primeiro, segundo, execucao, curso, turma, produto, aluno, matricula, workerA, workerB] =
  Array.from({ length: 11 }, () => randomUUID())

function executar(sql) {
  const r = spawnSync('docker', args, { input: sql, encoding: 'utf8', timeout: 15000 })
  assert.equal(r.status, 0, r.stderr || String(r.error))
  return r.stdout.trim()
}

function conectar() {
  const processo = spawn('docker', args, { stdio: ['pipe', 'pipe', 'inherit'] })
  const saida = createInterface({ input: processo.stdout })[Symbol.asyncIterator]()
  const terminou = once(processo, 'close')
  return {
    async consultar(sql) {
      processo.stdin.write(sql + '\n')
      const linha = await saida.next()
      assert.equal(linha.done, false)
      return linha.value
    },
    async encerrar() {
      processo.stdin.end()
      await terminou
    }
  }
}

const contexto = (id) => `begin; set local statement_timeout='15s';
  set local role magika_integracao; set local request.jwt.claims='${JSON.stringify({ sub: id, role: 'magika_integracao' })}';`
const totalBloqueios = "select count(*) from pg_constraint where conname='integracao_bloqueada';"
assert.equal(executar(totalBloqueios), '15')
executar(`begin;
  ${tabelas.map(t => `alter table public.${t} drop constraint integracao_bloqueada;`).join('\n')}
  insert into auth.users(id) values ('${admin}'),('${primeiro}'),('${segundo}');
  insert into integracao_privada.identidades(usuario_id,papel)
    values ('${admin}','administrador'),('${primeiro}','executor'),('${segundo}','executor');
  insert into integracao_privada.execucoes(id,nome,status,criada_por)
    values ('${execucao}','Concorrência de criação','ativa','${admin}');
  insert into integracao_privada.autorizacoes(execucao_id,usuario_id,autorizada_por,valida_ate)
    values ('${execucao}','${primeiro}','${admin}',now()+interval '1 hour'),
           ('${execucao}','${segundo}','${admin}',now()+interval '1 hour');
  insert into public.cursos(id,nome,formato,execucao_integracao_id) values ('${curso}','Fixture','turma','${execucao}');
  insert into public.turmas(id,curso_id,nome,inicio_em,execucao_integracao_id)
    values ('${turma}','${curso}','Fixture',now(),'${execucao}');
  insert into public.produtos(id,curso_id,turma_id,nome,tipo,duracao_dias,execucao_integracao_id)
    values ('${produto}','${curso}','${turma}','Fixture','matricula_turma',30,'${execucao}');
  insert into public.alunos(id,nome,telefone,execucao_integracao_id)
    values ('${aluno}','Fixture','+558191000001','${execucao}');
  insert into public.matriculas(id,aluno_id,curso_id,turma_id,produto_id,status,execucao_integracao_id)
    values ('${matricula}','${aluno}','${curso}','${turma}','${produto}','solicitada','${execucao}');
  insert into public.pagamentos(aluno_id,matricula_id,produto_id,valor,status,execucao_integracao_id)
    values ('${aluno}','${matricula}','${produto}',1,'aprovado','${execucao}');
  commit;`)

const a = conectar()
const b = conectar()
try {
  const pidA = Number(await a.consultar(contexto(primeiro) + ' select pg_backend_pid();'))
  const pidB = Number(await b.consultar(contexto(segundo) + ' select pg_backend_pid();'))
  assert.ok(pidA > 0 && pidB > 0 && pidA !== pidB)
  const reserva = JSON.parse(await a.consultar(
    `select to_jsonb(r)-'lease_token' from public.reservar_criacao_grupo_whatsapp_integracao('${execucao}','${turma}','${workerA}') r;`))
  assert.equal(reserva.status, 'reserva_adquirida')
  const tentativa = b.consultar(
    `select public.reservar_criacao_grupo_whatsapp_multipla_integracao('${execucao}','${turma}','${workerB}',240,2);`)
  tentativa.catch(() => {})
  let bloqueado = false
  for (let i = 0; i < 80 && !bloqueado; i++) {
    bloqueado = await a.consultar(`select ${pidA} = any(pg_blocking_pids(${pidB}));`) === 't'
    if (!bloqueado) await aguardar(25)
  }
  assert.equal(await a.consultar("commit; select 'commit';"), 'commit')
  const concorrente = JSON.parse(await tentativa)
  assert.equal(bloqueado, true)
  assert.equal(concorrente.operacao_id, reserva.operacao_id)
  assert.equal(concorrente.lease_token, null)
  assert.equal(executar(`select count(*) from public.operacoes_criacao_grupo_whatsapp where turma_id='${turma}' and executor_integracao_lease_id='${primeiro}';`), '1')
  console.log(JSON.stringify({ pidA, pidB, bloqueado, operacaoUnica: true, leasePreservado: true }))
} finally {
  await Promise.all([a.encerrar(), b.encerrar()])
  executar(`begin;
    ${[...tabelas].reverse().map(t => `delete from public.${t} where execucao_integracao_id='${execucao}';`).join('\n')}
    delete from integracao_privada.autorizacoes where execucao_id='${execucao}';
    delete from integracao_privada.execucoes where id='${execucao}';
    delete from integracao_privada.identidades where usuario_id in ('${admin}','${primeiro}','${segundo}');
    delete from auth.users where id in ('${admin}','${primeiro}','${segundo}');
    ${tabelas.map(t => `alter table public.${t} add constraint integracao_bloqueada check (execucao_integracao_id is null);`).join('\n')}
    commit;`)
  assert.equal(executar(totalBloqueios), '15')
}
