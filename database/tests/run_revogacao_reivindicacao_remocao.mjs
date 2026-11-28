import assert from 'node:assert/strict'
import { spawn, spawnSync } from 'node:child_process'
import { randomUUID } from 'node:crypto'
import { once } from 'node:events'
import { createInterface } from 'node:readline'
import { setTimeout as delay } from 'node:timers/promises'

const database = process.argv[2]
assert.match(database ?? '', /^magika_reivindicacoes_[a-f0-9]{8}$/)
const args = ['exec', '-i', 'magika-postgres-auditoria', 'psql', '-XAtq', '-U', 'postgres',
  '-d', database, '-v', 'ON_ERROR_STOP=1']
const [admin, executor, execucao, worker, operacao] = Array.from({ length: 5 }, () => randomUUID())

function executar(sql) {
  const resultado = spawnSync('docker', args, { input: sql, encoding: 'utf8', timeout: 10000 })
  assert.equal(resultado.status, 0, resultado.stderr || String(resultado.error))
  return resultado.stdout.trim()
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

const contexto = (id) => `begin; set local statement_timeout = '15s';
  set local role magika_integracao; set local request.jwt.claims = '${JSON.stringify({ sub: id, role: 'magika_integracao' })}';`

executar(`begin;
  insert into auth.users(id) values ('${admin}'),('${executor}');
  insert into integracao_privada.identidades(usuario_id,papel)
    values ('${admin}','administrador'),('${executor}','executor');
  insert into integracao_privada.execucoes(id,nome,status,criada_por)
    values ('${execucao}','Teste de revogação concorrente','ativa','${admin}');
  insert into integracao_privada.autorizacoes(execucao_id,usuario_id,autorizada_por,valida_ate)
    values ('${execucao}','${executor}','${admin}',now()+interval '1 hour');
  commit;`)

const administrativo = conectar()
const reivindicante = conectar()
try {
  const pidAdmin = Number(await administrativo.consultar(contexto(admin) + ' select pg_backend_pid();'))
  const pidExecutor = Number(await reivindicante.consultar(contexto(executor) + ' select pg_backend_pid();'))
  assert.ok(pidAdmin > 0 && pidExecutor > 0 && pidAdmin !== pidExecutor)
  assert.equal(await administrativo.consultar(
    `select public.revogar_executor_integracao('${execucao}','${executor}','teste');`), 't')
  const tentativa = reivindicante.consultar(`
    do $$ begin
      perform public.reivindicar_remocao_integracao('${execucao}','${worker}','${operacao}');
      raise exception 'Reivindicação deveria falhar por autorização';
    exception when insufficient_privilege then
      null;
    end $$;
    select '42501';`)
  tentativa.catch(() => {})
  let bloqueado = false
  for (let i = 0; i < 80 && !bloqueado; i++) {
    bloqueado = await administrativo.consultar(
      `select ${pidAdmin} = any(pg_blocking_pids(${pidExecutor}));`) === 't'
    if (!bloqueado) await delay(25)
  }
  assert.equal(await administrativo.consultar("commit; select 'commit';"), 'commit')
  assert.equal(await tentativa, '42501')
  assert.equal(bloqueado, true)
  console.log(JSON.stringify({ pidAdmin, pidExecutor, bloqueado, aposCommit: '42501' }))
} finally {
  await Promise.all([administrativo.encerrar(), reivindicante.encerrar()])
  executar(`begin;
    delete from integracao_privada.autorizacoes where execucao_id='${execucao}';
    delete from integracao_privada.execucoes where id='${execucao}';
    delete from integracao_privada.identidades where usuario_id in ('${admin}','${executor}');
    delete from auth.users where id in ('${admin}','${executor}');
    commit;`)
}
