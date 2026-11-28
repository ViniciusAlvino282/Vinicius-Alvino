import assert from 'node:assert/strict'
import { spawn, spawnSync } from 'node:child_process'
import { randomUUID } from 'node:crypto'
import { once } from 'node:events'
import { createInterface } from 'node:readline'
import { setTimeout as aguardar } from 'node:timers/promises'

const banco = process.argv[2]
assert.match(banco ?? '', /^magika_transicoes_[a-f0-9]{8}$/)
const args = ['exec', '-i', 'magika-postgres-auditoria', 'psql', '-XAtq', '-U', 'postgres',
  '-d', banco, '-v', 'ON_ERROR_STOP=1']
const turma = '33333333-3333-4333-8333-333333333301'
const worker = randomUUID()

function executar(sql) {
  const r = spawnSync('docker', args, { input: sql, encoding: 'utf8', timeout: 12000 })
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

const [operacao, credencial] = executar(`
  select operacao_id,lease_token from public.reservar_criacao_grupo_whatsapp('${turma}','${worker}')
  where status='reserva_adquirida';
`).split('|')
assert.ok(operacao && credencial)
const bloqueador = conectar()
const registro = conectar()
try {
  const pidRegistro = Number(await registro.consultar(
    "begin; set local statement_timeout='15s'; set local role service_role; select pg_backend_pid();"))
  const pidBloqueador = Number(await bloqueador.consultar('select pg_backend_pid();'))
  assert.ok(pidRegistro > 0 && pidBloqueador > 0 && pidRegistro !== pidBloqueador)
  await bloqueador.consultar(`update public.operacoes_criacao_grupo_whatsapp
    set lease_expires_at=clock_timestamp()+interval '3 seconds' where id='${operacao}';
    select 'prazo';`)
  assert.equal(await bloqueador.consultar(`begin; select id from public.operacoes_criacao_grupo_whatsapp
    where id='${operacao}' for update;`), operacao)
  const resposta = registro.consultar(`select public.marcar_falha_criacao_grupo_whatsapp(
    '${operacao}','${worker}','${credencial}','Fixture');`)
  resposta.catch(() => {})
  let bloqueado = false
  for (let i = 0; i < 80 && !bloqueado; i++) {
    bloqueado = await bloqueador.consultar(
      `select ${pidBloqueador}=any(pg_blocking_pids(${pidRegistro}));`) === 't'
    if (!bloqueado) await aguardar(25)
  }
  assert.equal(await bloqueador.consultar(`select pg_sleep(greatest(0,
    extract(epoch from (lease_expires_at-clock_timestamp())))+0.05)::text || 'expirou'
    from public.operacoes_criacao_grupo_whatsapp where id='${operacao}';`), 'expirou')
  assert.equal(await bloqueador.consultar("commit; select 'commit';"), 'commit')
  assert.equal(await resposta, 'f')
  assert.equal(bloqueado, true)
  assert.equal(executar(`select status from public.operacoes_criacao_grupo_whatsapp where id='${operacao}';`), 'processando')
  console.log(JSON.stringify({ pidBloqueador, pidRegistro, bloqueado, falhaRecusadaAposExpiracao: true }))
} finally {
  await Promise.all([bloqueador.encerrar(), registro.encerrar()])
  executar(`delete from public.operacoes_criacao_grupo_whatsapp where id='${operacao}' and worker_id='${worker}';`)
}
