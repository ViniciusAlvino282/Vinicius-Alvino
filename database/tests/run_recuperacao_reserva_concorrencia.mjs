
import assert from 'node:assert/strict'
import { spawn, spawnSync } from 'node:child_process'
import { randomUUID } from 'node:crypto'
import { once } from 'node:events'
import { readFileSync } from 'node:fs'
import { createInterface } from 'node:readline'
import { setTimeout as pause } from 'node:timers/promises'

const db = process.argv[2]
assert.match(db ?? '', /^magika_reinsercao_[a-f0-9]{8}$/)
const args = ['exec','-i','magika-postgres-auditoria','psql','-XAtq','-U','postgres','-d',db,'-v','ON_ERROR_STOP=1']
const quote = valor => "'" + String(valor).replaceAll("'", "''") + "'"
const source = readFileSync(new URL('./correlacao_hibrida_criacao.sql', import.meta.url), 'utf8')
const setup = source.split('  if public.recuperar_jid_criacao_whatsapp')[0] +
  "perform set_config('magika.fixture.recuperacao',journal::text,false); end $$;" +
  "select current_setting('magika.fixture.recuperacao'); commit;"
const fixture = spawnSync('docker', args, { input: setup, encoding: 'utf8' })
assert.equal(fixture.status, 0, fixture.stderr)
const journal = JSON.parse(fixture.stdout.trim())
const executor = randomUUID()
const recuperar = 'select public.recuperar_jid_criacao_whatsapp(' +
  [journal.operacaoId, executor, journal.ambiente, JSON.stringify(journal), '{}'].map(quote).join(',') + ')'

function conectar() {
  const p = spawn('docker',args,{ stdio: ['pipe','pipe','inherit'] })
  const linhas = createInterface({ input: p.stdout })[Symbol.asyncIterator]()
  const fim = once(p, 'close')
  return {
    async consultar(sql) {
      p.stdin.write(sql + ';' + String.fromCharCode(10))
      const linha = await linhas.next()
      assert.equal(linha.done, false)
      return linha.value
    },
    async encerrar() {
      p.stdin.end()
      await fim
    }
  }
}

const a = conectar()
const b = conectar()
try {
  const [pidA,pidB] = await Promise.all([a.consultar('select pg_backend_pid()'),b.consultar('select pg_backend_pid()')])
  assert.notEqual(pidA,pidB)
  const primeiro = await a.consultar('begin; ' + recuperar)

  const reserva = 'select public.reservar_criacao_grupo_whatsapp_multipla('+
    [journal.turmaId,randomUUID()].map(quote).join(',')+",240,5)->>'status'"
  const segundo = b.consultar(reserva)
  let bloqueado
  try {
    for (let i=0; i<80; i++) {
      bloqueado = await a.consultar('select ' + pidA + '=any(pg_blocking_pids(' + pidB + '))')
      if (bloqueado === 't') break
      await pause(25)
    }
  } finally {
    await a.consultar("commit; select 'commit'")
  }
  assert.equal(bloqueado,'t')
  assert.equal(primeiro,'jid_recuperado')
  const depois = await segundo
  assert.equal(depois,'indeterminada')
  const estado = await a.consultar("select json_build_object('status',o.status,'jid',o.whatsapp_group_jid," +
    "'investigacoes',(select count(*) from public.investigacoes_criacao_whatsapp where operacao_id=o.id)," +
    "'periodos',(select count(*) from public.periodos_acesso p where p.grupo_id=o.grupo_whatsapp_id)," +
    "'grupos',(select count(*) from public.grupos_whatsapp g where g.whatsapp_group_id=o.whatsapp_group_jid))" +
    " from public.operacoes_criacao_grupo_whatsapp o where id=" + quote(journal.operacaoId))
  assert.deepEqual(JSON.parse(estado), { status: 'indeterminada', jid: journal.jid, investigacoes: 1, periodos: 0, grupos: 0 })

  assert.equal(await b.consultar('select count(*) from public.operacoes_criacao_grupo_whatsapp where turma_id='+quote(journal.turmaId)),'1')
  console.log(JSON.stringify({ cenario:25,pidA,pidB,bloqueadoPor:pidA,primeiro,segundo:depois,estado:JSON.parse(estado) }))
} finally {
  await Promise.all([a.encerrar(),b.encerrar()])
}
