
import assert from 'node:assert/strict'
import { spawn, spawnSync } from 'node:child_process'
import { randomUUID } from 'node:crypto'
import { once } from 'node:events'
import { readFileSync } from 'node:fs'
import { createInterface } from 'node:readline'
import { setTimeout as pause } from 'node:timers/promises'

const db = process.argv[2]
assert.match(db ?? '', /^magika_hibrida_[a-f0-9]{8}$/)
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


const modo = process.argv[3] ?? 'recuperacao'
assert.ok(['recuperacao','registro_normal'].includes(modo))
const workerB = randomUUID()
const leaseB = randomUUID()
const jB={...journal,operacaoId:randomUUID(),turmaId:randomUUID(),referencia:'123456789ABCDEFG',nome:'Fixture B [MG-123456789ABCDEFG]'}
const clone = spawnSync('docker',args,{encoding:'utf8',input:
  'begin; insert into public.turmas select (jsonb_populate_record(null::public.turmas,to_jsonb(t) || '+
  quote(JSON.stringify({id:jB.turmaId,nome:'Fixture isolada JID'}))+'::jsonb)).* from public.turmas t where id='+quote(journal.turmaId)+';'+
  'insert into public.operacoes_criacao_grupo_whatsapp select (jsonb_populate_record(null::public.operacoes_criacao_grupo_whatsapp,to_jsonb(o) || '+
  quote(JSON.stringify({id:jB.operacaoId,turma_id:jB.turmaId,
    referencia_criacao:jB.referencia,nome_enviado:jB.nome,
    ...(modo==='registro_normal' && {status:'processando',worker_id:workerB,lease_token:leaseB,
      lease_expires_at:new Date(Date.now()+240000).toISOString()})}))+
  '::jsonb)).* from public.operacoes_criacao_grupo_whatsapp o where id='+quote(journal.operacaoId)+';commit;'})
assert.equal(clone.status,0,clone.stderr)
const recuperar = j => 'select public.recuperar_jid_criacao_whatsapp(' +
  [j.operacaoId, executor, j.ambiente, JSON.stringify(j), '{}'].map(quote).join(',') + ')'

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
  const primeiro = await a.consultar('begin; ' + recuperar(journal))

  // Captura apenas a rejeicao de JID esperada, preservando a sessao para aferir o estado.

  const delimitador=String.fromCharCode(36,36)
  const registro = "do " + delimitador + " begin perform public.registrar_grupo_criado_whatsapp(" +
    [jB.operacaoId,workerB,leaseB,journal.jid].map(quote).join(',') +
    "); raise exception 'Registro inesperadamente aceito'; exception when raise_exception then " +
    "if sqlerrm <> 'JID ja associado a outra operacao ou turma.' then raise; end if; end " + delimitador +
    "; select 'registro_rejeitado'"
  const segundo = b.consultar(modo==='registro_normal' ? registro : recuperar(jB))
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
  assert.equal(depois,modo==='registro_normal'?'registro_rejeitado':'vinculo_incompativel')
  const estado = await a.consultar("select json_build_object('status',o.status,'jid',o.whatsapp_group_jid," +
    "'investigacoes',(select count(*) from public.investigacoes_criacao_whatsapp where operacao_id=o.id)," +
    "'periodos',(select count(*) from public.periodos_acesso p where p.grupo_id=o.grupo_whatsapp_id)," +
    "'grupos',(select count(*) from public.grupos_whatsapp g where g.whatsapp_group_id=o.whatsapp_group_jid))" +
    " from public.operacoes_criacao_grupo_whatsapp o where id=" + quote(journal.operacaoId))
  assert.deepEqual(JSON.parse(estado), { status: 'indeterminada', jid: journal.jid, investigacoes: 1, periodos: 0, grupos: 0 })

  const rival = JSON.parse(await b.consultar("select json_build_object('status',o.status,'jid',o.whatsapp_group_jid," +
    "'investigacoes',(select count(*) from public.investigacoes_criacao_whatsapp where operacao_id=o.id)," +
    "'vinculos',(select count(*) from public.turmas_grupos_whatsapp where turma_id=o.turma_id))" +
    " from public.operacoes_criacao_grupo_whatsapp o where id="+quote(jB.operacaoId)))
  assert.deepEqual(rival,{status:modo==='registro_normal'?'processando':'indeterminada',jid:null,investigacoes:modo==='registro_normal'?0:1,vinculos:0})
  console.log(JSON.stringify({ modo,pidA,pidB,bloqueadoPor:pidA,primeiro,segundo:depois,estado:JSON.parse(estado),rival }))
} finally {
  await Promise.all([a.encerrar(),b.encerrar()])
}
