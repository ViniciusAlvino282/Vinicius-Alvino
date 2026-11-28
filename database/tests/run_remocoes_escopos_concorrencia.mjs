import assert from 'node:assert/strict'
import { spawn, spawnSync } from 'node:child_process'
import { randomUUID } from 'node:crypto'
import { once } from 'node:events'
import { createInterface } from 'node:readline'
import { setTimeout as aguardar } from 'node:timers/promises'

const banco = process.argv[2]
assert.match(banco ?? '', /^magika_recuperacao_auth_[a-f0-9]{8}$/)
const args = ['exec', '-i', 'magika-postgres-auditoria', 'psql', '-XAtq', '-U', 'postgres',
  '-d', banco, '-v', 'ON_ERROR_STOP=1']
const tabelas = ['alunos', 'grupos_whatsapp', 'participacoes_grupo', 'operacoes_grupo_whatsapp']
const [admin, rival, execucaoA, execucaoB] = Array.from({ length: 4 }, () => randomUUID())
const [a, b, producao] = [execucaoA, execucaoB, null].map((escopo) => ({
  escopo, aluno: randomUUID(), grupo: randomUUID(), operacao: randomUUID(),
  executor: escopo ? randomUUID() : null, worker: randomUUID()
}))
const id = (v) => v === null ? 'null' : `'${v}'`
const total = "select count(*) from pg_constraint where conname='integracao_bloqueada' and convalidated;"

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

function contexto(executor) {
  if (!executor) return "begin; set local statement_timeout='10s'; set local role service_role;"
  return `begin; set local statement_timeout='10s'; set local role magika_integracao;
    set local request.jwt.claims='${JSON.stringify({ sub: executor, role: 'magika_integracao' })}';`
}

function reivindicar(caso) {
  const funcao = caso.escopo
    ? `reivindicar_remocao_integracao(${id(caso.escopo)},${id(caso.worker)},${id(caso.operacao)})`
    : `reivindicar_remocao_especifica_grupo_whatsapp(${id(caso.worker)},${id(caso.operacao)})`
  return `select coalesce(string_agg(operacao_id::text,','),'sem_lease') from public.${funcao};`
}

assert.equal(executar(total), '15')
executar(`begin;
  ${tabelas.map(t => `alter table public.${t} drop constraint integracao_bloqueada;`).join('\n')}
  insert into auth.users(id) values ('${admin}'),('${rival}'),('${a.executor}'),('${b.executor}');
  insert into integracao_privada.identidades(usuario_id,papel) values
    ('${admin}','administrador'),('${rival}','executor'),('${a.executor}','executor'),('${b.executor}','executor');
  insert into integracao_privada.execucoes(id,nome,status,criada_por) values
    ('${execucaoA}','A','ativa','${admin}'),('${execucaoB}','B','ativa','${admin}');
  insert into integracao_privada.autorizacoes(execucao_id,usuario_id,autorizada_por,valida_ate) values
    ('${execucaoA}','${a.executor}','${admin}',now()+interval '1 hour'),
    ('${execucaoA}','${rival}','${admin}',now()+interval '1 hour'),
    ('${execucaoB}','${b.executor}','${admin}',now()+interval '1 hour');
  ${[a,b,producao].map(c => `
    insert into public.alunos(id,nome,telefone,execucao_integracao_id)
      values ('${c.aluno}','Fixture','+558191000001',${id(c.escopo)});
    insert into public.grupos_whatsapp(id,nome,whatsapp_group_id,ativo,autorizado,disponivel_no_whatsapp,modo_operacao,execucao_integracao_id)
      values ('${c.grupo}','Fixture','${c.escopo ? `mg-int-${c.grupo}@g.us` : '120363000028008899@g.us'}',
              true,true,true,'operacao_controlada',${id(c.escopo)});
    insert into public.participacoes_grupo(aluno_id,grupo_id,status,execucao_integracao_id)
      values ('${c.aluno}','${c.grupo}','remocao_pendente',${id(c.escopo)});
    insert into public.operacoes_grupo_whatsapp(id,aluno_id,grupo_id,acao,status,execucao_integracao_id)
      values ('${c.operacao}','${c.aluno}','${c.grupo}','remover','pendente',${id(c.escopo)});
  `).join('\n')}
  commit;`)

const [sessaoA, sessaoB, sessaoProducao, sessaoRival] = Array.from({ length: 4 }, conectar)
try {
  const pidA = Number(await sessaoA.consultar(contexto(a.executor) + ' select pg_backend_pid();'))
  const pidRival = Number(await sessaoRival.consultar(contexto(rival) + ' select pg_backend_pid();'))
  assert.ok(pidA > 0 && pidRival > 0 && pidA !== pidRival)
  assert.equal(await sessaoA.consultar(reivindicar(a)), a.operacao)
  const concorrente = sessaoRival.consultar(reivindicar({ ...a, worker: randomUUID() }))
  concorrente.catch(() => {})
  let bloqueado = false
  for (let tentativa = 0; tentativa < 80 && !bloqueado; tentativa++) {
    bloqueado = await sessaoA.consultar(`select ${pidA}=any(pg_blocking_pids(${pidRival}));`) === 't'
    if (!bloqueado) await aguardar(25)
  }
  assert.equal(bloqueado, true)
  const outros = await Promise.all([
    sessaoB.consultar(contexto(b.executor) + reivindicar(b)),
    sessaoProducao.consultar(contexto(null) + reivindicar(producao))
  ])
  assert.deepEqual(outros, [b.operacao, producao.operacao])
  assert.equal(await sessaoA.consultar("commit; select 'commit';"), 'commit')
  assert.equal(await concorrente, 'sem_lease')
  assert.equal(executar(`select count(*) from public.operacoes_grupo_whatsapp
    where id='${a.operacao}' and executor_integracao_lease_id='${a.executor}' and tentativas=1;`), '1')
  console.log(JSON.stringify({ pidA, pidRival, rivalAguardou: true,
    bEProducaoReivindicaramAntesDoCommitDeA: true, segundoLeaseEmA: false }))
} finally {
  await Promise.all([sessaoA, sessaoB, sessaoProducao, sessaoRival].map(s => s.encerrar()))
  executar(`begin;
    ${[a,b,producao].map(c => `
      delete from public.operacoes_grupo_whatsapp where id='${c.operacao}';
      delete from public.participacoes_grupo where aluno_id='${c.aluno}' and grupo_id='${c.grupo}';
      delete from public.grupos_whatsapp where id='${c.grupo}';
      delete from public.alunos where id='${c.aluno}';
    `).join('\n')}
    delete from integracao_privada.autorizacoes where execucao_id in ('${execucaoA}','${execucaoB}');
    delete from integracao_privada.execucoes where id in ('${execucaoA}','${execucaoB}');
    delete from integracao_privada.identidades where usuario_id in ('${admin}','${rival}','${a.executor}','${b.executor}');
    delete from auth.users where id in ('${admin}','${rival}','${a.executor}','${b.executor}');
    ${tabelas.map(t => `alter table public.${t} add constraint integracao_bloqueada check (execucao_integracao_id is null);`).join('\n')}
    commit;`)
  assert.equal(executar(total), '15')
}
