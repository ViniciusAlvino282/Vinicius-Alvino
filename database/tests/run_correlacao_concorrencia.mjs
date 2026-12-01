
import assert from 'node:assert/strict'
import { spawn, spawnSync } from 'node:child_process'
import { randomUUID } from 'node:crypto'
import { readFileSync } from 'node:fs'
import { createInterface } from 'node:readline'
import { aguardarComPrazo, encerrarProcesso, observarProcesso } from './processos_homologacao_etapa15.mjs'
import { setTimeout as pause } from 'node:timers/promises'

const db = process.argv[2]
const container = process.argv[3] || 'magika-postgres-auditoria'
if (process.argv[3]) {
  assert.match(container, /^magika-catalogo-[0-9a-f]{10}$/)
  assert.match(db ?? '', /^magika_concorrencia_[0-9a-f]{10}$/)
} else {
  assert.match(db ?? '', /^magika_hibrida_[a-f0-9]{8}$/)
}
const args = ['exec','-i',container,'psql','-XAtq','-U','postgres','-d',db,'-v','ON_ERROR_STOP=1']
const quote = valor => "'" + String(valor).replaceAll("'", "''") + "'"
const source = readFileSync(new URL('./correlacao_hibrida_criacao.sql', import.meta.url), 'utf8')
const setup = source.split('  if public.recuperar_jid_criacao_whatsapp')[0] +
  "perform set_config('magika.fixture.recuperacao',journal::text,false); end $$;" +
  "select current_setting('magika.fixture.recuperacao'); commit;"
const fixture = spawnSync('docker', args, { input: setup, encoding: 'utf8', timeout: 30000 })
if (fixture.error) throw fixture.error
assert.equal(fixture.status, 0, fixture.stderr)
const journal = JSON.parse(fixture.stdout.trim())
const executor = randomUUID()
const recuperar = 'select public.recuperar_jid_criacao_whatsapp(' +
  [journal.operacaoId, executor, journal.ambiente, JSON.stringify(journal), '{}'].map(quote).join(',') + ')'

function conectar() {
  const p = spawn('docker',args,{ stdio: ['pipe','pipe','inherit'] })
  const linhas = createInterface({ input: p.stdout })[Symbol.asyncIterator]()
  const fim = observarProcesso(p)
  let pendente = false
  p.stdin.on('error', () => {}) // A saída/timeout do processo informa a falha da consulta.
  return {
    async consultar(sql) {
      assert.equal(pendente, false, 'Consulta concorrente na mesma conexão')
      pendente = true
      try {
        p.stdin.write(sql + ';' + String.fromCharCode(10))
        const linha = await aguardarComPrazo(
          Promise.race([linhas.next(), fim.then(r => { throw new Error('psql encerrou: '+JSON.stringify(r)) })]),
          16000, 'consulta de correlação', () => p.kill()
        )
        assert.equal(linha.done, false)
        return linha.value
      } finally { pendente = false }
    },
    async encerrar() {
      await encerrarProcesso(p, fim)
    }
  }
}

const a = conectar()
const b = conectar()
let erroPrincipal
try {
  const [pidA,pidB] = await Promise.all([a.consultar('select pg_backend_pid()'),b.consultar('select pg_backend_pid()')])
  assert.notEqual(pidA,pidB)
  const primeiro = await a.consultar('begin; ' + recuperar)
  const segundo = b.consultar(recuperar).then(valor=>({valor}),erro=>({erro}))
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
  const resposta = await segundo
  if (resposta.erro) throw resposta.erro
  const depois = resposta.valor
  assert.equal(depois,'jid_ja_persistido')
  const estado = await a.consultar("select json_build_object('status',o.status,'jid',o.whatsapp_group_jid," +
    "'investigacoes',(select count(*) from public.investigacoes_criacao_whatsapp where operacao_id=o.id)," +
    "'periodos',(select count(*) from public.periodos_acesso p where p.grupo_id=o.grupo_whatsapp_id)," +
    "'grupos',(select count(*) from public.grupos_whatsapp g where g.whatsapp_group_id=o.whatsapp_group_jid))" +
    " from public.operacoes_criacao_grupo_whatsapp o where id=" + quote(journal.operacaoId))
  assert.deepEqual(JSON.parse(estado), { status: 'indeterminada', jid: journal.jid, investigacoes: 2, periodos: 0, grupos: 0 })
  console.log(JSON.stringify({ pidA,pidB,bloqueadoPor:pidA,primeiro,segundo:depois,estado:JSON.parse(estado) }))
} catch (erro) {
  erroPrincipal = erro
  throw erro
} finally {
  const resultados = await Promise.allSettled([a.encerrar(),b.encerrar()])
  const falhas = resultados.filter(r=>r.status==='rejected').map(r=>r.reason)
  if (falhas.length) {
    if (erroPrincipal) console.error('Falhas adicionais na limpeza:', falhas.map(e=>e.message))
    else throw new AggregateError(falhas,'Falha ao encerrar conexões')
  }
}
