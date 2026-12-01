import assert from 'node:assert/strict'
import { spawn } from 'node:child_process'
import { randomUUID } from 'node:crypto'
import { observarProcesso, encerrarProcesso } from './processos_homologacao_etapa15.mjs'
import { createInterface } from 'node:readline'
import { setTimeout as sleep } from 'node:timers/promises'

const db = process.argv[2]
const container = process.argv[3] || 'magika-postgres-auditoria'
if (process.argv[3]) {
  assert.match(container, /^magika-catalogo-[0-9a-f]{10}$/)
  assert.match(db ?? '', /^magika_concorrencia_[0-9a-f]{10}$/)
} else {
  assert.match(db ?? '', /^magika_overlap_validacao_[0-9a-f]{8}$/)
}
const grupo = 'a9000000-0000-4000-8000-000000000003'
const outroGrupo = 'a9000000-0000-4000-8000-000000000004'
const aluno = n => 'a9100000-0000-4000-8000-' + String(n).padStart(12, '0')
const produto = dias => 'a9000000-0000-4000-8000-' + String(dias).padStart(11, '0') + '1'
const q = valor => "'" + String(valor).replaceAll("'", "''") + "'"
const tokens = new Map()
const evidencia = q(JSON.stringify({
  consulta_whatsapp_confirmada: true,
  membro_encontrado: true,
  membro_ja_estava_no_grupo: true
})) + '::jsonb'

function log(evento, contexto = {}) {
  let linha = JSON.stringify({ instante: new Date().toISOString(), evento, ...contexto })
  for (const [token, apelido] of tokens) linha = linha.replaceAll(token, apelido)
  console.log(linha)
}

function registrarToken(token) {
  if (token && !tokens.has(token)) tokens.set(token, '[LEASE_' + (tokens.size + 1) + ']')
}

function conectar(nome) {
  const processo = spawn('docker', [
    'exec', '-i', container, 'psql', '-X', '-Atq',
    '-U', 'postgres', '-d', db, '-v', 'VERBOSITY=terse'
  ], { stdio: ['pipe', 'pipe', 'pipe'] })
  const saiu = observarProcesso(processo)
  let pendente
  let sequencia = 0
  createInterface({ input: processo.stdout }).on('line', linha => {
    if (!pendente) return
    if (!linha.startsWith(pendente.marcador + ' ')) {
      pendente.linhas.push(linha)
      return
    }
    const aguardo = pendente
    pendente = undefined
    clearTimeout(aguardo.timer)
    try {
      const rows = aguardo.linhas.map(l => JSON.parse(l))
      for (const row of rows) registrarToken(row?.lease_token)
      const state = linha.split(' ')[1]
      log('resposta', { nome, consulta: aguardo.consulta, state, rows })
      aguardo.resolve({ state, rows })
    } catch (erro) {
      aguardo.reject(erro)
    }
  })
  processo.stderr.on('data', trecho => log('postgres', { nome, mensagem: trecho.toString() }))
  function rejeitarPendente(erro) {
    const aguardo = pendente
    pendente = undefined
    if (!aguardo) return
    clearTimeout(aguardo.timer)
    aguardo.reject(erro)
  }
  processo.stdin.on('error', rejeitarPendente)
  processo.once('error', rejeitarPendente)
  processo.once('close', () => rejeitarPendente(new Error('PostgreSQL encerrou antes da resposta de ' + nome)))
  return {
    nome,
    query(sql) {
      assert(!pendente, 'Conexão com consulta em andamento')
      return new Promise((resolve, reject) => {
        const marcador = 'FIM_' + nome + '_' + (++sequencia)
        const timer = setTimeout(() => {
          rejeitarPendente(new Error('Tempo limite em ' + nome))
          processo.kill('SIGKILL')
        }, 16000)
        pendente = { marcador, linhas: [], timer, resolve, reject, consulta: sql }
        processo.stdin.write(sql + ';\n\\echo ' + marcador + ' :SQLSTATE\n')
      })
    },
    async close() {
      const {codigo} = await encerrarProcesso(processo, saiu)
      log('conexao_encerrada', { nome, codigo })
    }
  }
}

async function ok(conn, comando) {
  const r = await conn.query(comando)
  assert.equal(r.state, '00000')
  return r.rows[0]
}

async function comprovarContencao(a, b, comando) {
  const pendente = b.query(comando).then(valor=>({valor}),erro=>({erro}))
  let evid
  try {
    for (let i = 0; i < 60; i++) {
      const estado = await ok(a, "select jsonb_build_object('A',pg_backend_pid(),'B',pid,'bloqueadores',pg_blocking_pids(pid),'tipo',wait_event_type,'espera',wait_event) from pg_stat_activity where pid=" + b.pid)
      if (estado?.bloqueadores.includes(a.pid)) {
        evid = estado
        log('bloqueio_comprovado', evid)
        break
      }
      await sleep(40)
    }
  } finally {
    await ok(a, 'commit')
  }
  const resposta = await pendente
  if (resposta.erro) throw resposta.erro
  const segundo = resposta.valor
  assert(evid, 'B não foi observado sob bloqueio de A')
  return segundo
}

async function compra(conn, n, dias, referencia) {
  const r = await ok(conn, 'select to_jsonb(r) from public.registrar_renovacao_acesso(' +
    [aluno(n), grupo, produto(dias), 'manual', referencia, 'aprovado'].map(q).join(',') + ') r')
  assert.equal(r.periodo_acesso_id, null)
  return ok(conn, "select jsonb_build_object('op',id,'pagamento',pagamento_id,'base',periodo_base_id) from public.operacoes_grupo_whatsapp where grupo_id=" +
    q(grupo) + ' and pagamento_id=' + q(r.pagamento_id))
}

async function reivindicar(conn, op, worker) {
  const r = await ok(conn, 'select to_jsonb(r) from public.reivindicar_inclusao_especifica_grupo_whatsapp(' +
    [worker, op.op].map(q).join(',') + ',240) r')
  assert.equal(r.operacao_id, op.op)
  return r
}

const confirmar = (op, worker, token) => 'select to_jsonb(r) from public.confirmar_inclusao_grupo_whatsapp(' +
  [op.op, worker, token].map(q).join(',') + ',null,' + evidencia + ') r'

async function conferirPar(conn, n, base, primeira, segunda, diasPrimeira, diasSegunda) {
  const resultado = await ok(conn, "select jsonb_build_object('ok_a',a.inicio_em=base.termina_em and a.renovado_de=base.id and a.termina_em=((a.inicio_em at time zone 'America/New_York')+make_interval(days=>" + diasPrimeira +
    ")) at time zone 'America/New_York','ok_b',b.inicio_em=a.termina_em and b.renovado_de=a.id and b.termina_em=((b.inicio_em at time zone 'America/New_York')+make_interval(days=>" + diasSegunda +
    ")) at time zone 'America/New_York','grupo',a.grupo_id=b.grupo_id and a.grupo_id=" + q(grupo) +
    ",'periodos',(select count(*) from public.periodos_acesso where aluno_id=a.aluno_id and grupo_id=a.grupo_id and pagamento_id is not null),'base',base.termina_em,'inicio_a',a.inicio_em,'fim_a',a.termina_em,'inicio_b',b.inicio_em,'fim_b',b.termina_em,'alheio',(select count(*) from public.periodos_acesso where aluno_id=a.aluno_id and grupo_id=" + q(outroGrupo) +
    " and pagamento_id is null)) from public.periodos_acesso a,public.periodos_acesso b,public.periodos_acesso base where a.id=" + q(primeira.periodo_acesso_id) +
    ' and b.id=' + q(segunda.periodo_acesso_id) + ' and base.id=' + q(base) + ' and a.aluno_id=' + q(aluno(n)))
  assert(resultado.ok_a && resultado.ok_b && resultado.grupo)
  assert.equal(resultado.periodos, 2)
  assert.equal(resultado.alheio, 1)
  log('encadeamento_validado', resultado)
}

const a = conectar('A')
const b = conectar('B')
const wa = randomUUID()
const wb = randomUUID()
let erroPrincipal
try {
  for (const c of [a, b]) {
    const info = await ok(c, "select jsonb_build_object('pid',pg_backend_pid(),'versao',current_setting('server_version'),'banco',current_database())")
    assert.match(info.versao, /^17\./)
    c.pid = info.pid
    await ok(c, "set statement_timeout='12s'")
    log('conexao', { nome: c.nome, ...info })
  }
  assert.notEqual(a.pid, b.pid)
  const anterior = await compra(a, 5, 1, 'AUD-CONCORRENCIA-1')
  const posterior = await compra(b, 5, 2, 'AUD-CONCORRENCIA-2')
  assert.equal(anterior.base, posterior.base)
  await ok(a, "update public.pagamentos set pago_em=now()-interval '2 days' where id=" + q(anterior.pagamento))
  const claimA = await reivindicar(a, posterior, wa)
  const claimB = await reivindicar(b, anterior, wb)
  const comandoA = confirmar(posterior, wa, claimA.lease_token)
  const comandoB = confirmar(anterior, wb, claimB.lease_token)

  await ok(a, 'begin')
  const primeira = await ok(a, comandoA)
  const segunda = await comprovarContencao(a, b, comandoB)
  assert.equal(segunda.state, '00000')
  await conferirPar(a, 5, anterior.base, primeira, segunda.rows[0], 2, 1)
  assert.deepEqual(await ok(a, comandoA), primeira)
  assert.deepEqual(await ok(b, comandoB), segunda.rows[0])

  // Duas compras sem base compartilham a refer?ncia contratual, n?o um per?odo fict?cio.
  await ok(a, "update public.periodos_acesso set termina_em=now()-interval '1 day', status='vencido' where aluno_id=" + q(aluno(1)) + ' and grupo_id=' + q(grupo))
  const semBaseA = await compra(a, 1, 1, 'AUD-SEM-BASE-A')
  const semBaseB = await compra(b, 1, 2, 'AUD-SEM-BASE-B')
  assert.equal(semBaseA.base, null)
  assert.equal(semBaseB.base, null)
  const leaseSemA = await reivindicar(a, semBaseA, wa)
  const leaseSemB = await reivindicar(b, semBaseB, wb)
  await ok(a, 'begin')
  const periodoSemA = await ok(a, confirmar(semBaseA, wa, leaseSemA.lease_token))
  const periodoSemB = await comprovarContencao(a, b, confirmar(semBaseB, wb, leaseSemB.lease_token))
  assert.equal(periodoSemB.state, '00000')
  const semBaseDias = await ok(a, "select jsonb_build_object('inicio',pa.inicio_em,'meio',pa.termina_em,'fim',pb.termina_em,'valido',pa.inicio_em=(op.renovacao_referencia->>'inicio')::timestamptz and pa.renovado_de is null and pb.renovado_de=pa.id and pa.grupo_id=pb.grupo_id and pa.grupo_id=" + q(grupo) +
    " and pa.termina_em=pb.inicio_em and ((pa.termina_em at time zone 'America/New_York')-(pa.inicio_em at time zone 'America/New_York'))=interval '1 day' and ((pb.termina_em at time zone 'America/New_York')-(pb.inicio_em at time zone 'America/New_York'))=interval '2 days') from public.periodos_acesso pa, public.periodos_acesso pb, public.operacoes_grupo_whatsapp op where pa.id=" + q(periodoSemA.periodo_acesso_id) +
    ' and pb.id=' + q(periodoSemB.rows[0].periodo_acesso_id) + ' and op.id=' + q(semBaseA.op))
  assert.equal(semBaseDias.valido, true)
  log('sem_base_encadeada', semBaseDias)

  // Compra sem base primeiro. A cobertura concedida depois cria base para a
  // segunda compra e ? encontrada tamb?m pela primeira na hora da confirma??o.
  await ok(a, "update public.turmas set inicio_em=(current_date::timestamp at time zone 'America/New_York') where id='a9000000-0000-4000-8000-000000000002'")
  await ok(a, "update public.periodos_acesso set termina_em=now()-interval '1 day',status='vencido' where aluno_id=" + q(aluno(7)) + ' and grupo_id=' + q(grupo))
  const semBase = await compra(a, 7, 1, 'AUD-MISTO-SEM-BASE')
  assert.equal(semBase.base, null)
  const referencia = await ok(a, "select to_jsonb(renovacao_referencia->>'inicio') from public.operacoes_grupo_whatsapp where id=" + q(semBase.op))
  const baseNova = await ok(a, "insert into public.periodos_acesso(aluno_id,grupo_id,inicio_em,termina_em,status) values(" + [aluno(7), grupo, referencia].map(q).join(',') +
    ",now()+interval '2 days','ativo') returning to_jsonb(id)")
  const comBase = await compra(b, 7, 2, 'AUD-MISTO-COM-BASE')
  assert.equal(comBase.base, baseNova)
  const leaseMistoA = await reivindicar(a, semBase, wa)
  const leaseMistoB = await reivindicar(b, comBase, wb)
  await ok(a, 'begin')
  const periodoMistoA = await ok(a, confirmar(semBase, wa, leaseMistoA.lease_token))
  const periodoMistoB = await comprovarContencao(a, b, confirmar(comBase, wb, leaseMistoB.lease_token))
  assert.equal(periodoMistoB.state, '00000')
  await conferirPar(a, 7, baseNova, periodoMistoA, periodoMistoB.rows[0], 1, 2)
  log('misto_encadeado', { baseOriginalSemBase: null, baseOriginalComBase: baseNova })

  const renovacao = await compra(a, 6, 1, 'AUD-CONCORRENCIA-REMOCAO')
  const lease = await reivindicar(a, renovacao, wa)
  const tokenRemocao = randomUUID()
  registrarToken(tokenRemocao)
  const remocao = await ok(b, "insert into public.operacoes_grupo_whatsapp(aluno_id,grupo_id,acao,status,worker_id,lease_token,lease_expires_at) values (" +
    [aluno(6), grupo, 'remover', 'processando', wb, tokenRemocao].map(q).join(',') + ",now()+interval '3 minutes') returning to_jsonb(id)")
  await ok(a, 'begin')
  await ok(a, confirmar(renovacao, wa, lease.lease_token))
  const removido = await comprovarContencao(a, b, 'select to_jsonb(public.confirmar_remocao_grupo_whatsapp(' +
    [remocao, wb, tokenRemocao].map(q).join(',') + ",null,'{\"membro_ausente_confirmado\":true}'::jsonb))")
  assert.equal(removido.state, 'P0001')
  const final = await ok(a, "select jsonb_build_object('remocao',o.status,'participacao',p.status) from public.operacoes_grupo_whatsapp o join public.participacoes_grupo p using(aluno_id,grupo_id) where o.id=" + q(remocao))
  assert.deepEqual(final, { remocao: 'processando', participacao: 'membro' })
  log('resultado_final', { renovacoesConcorrentes: 6, replays: 2, remocaoBloqueada: true, semDuplicatas: true })
} catch (erro) {
  erroPrincipal = erro
  throw erro
} finally {
  const resultados = await Promise.allSettled([a.close(),b.close()])
  const falhas = resultados.filter(r=>r.status==='rejected').map(r=>r.reason)
  if (falhas.length) {
    if (erroPrincipal) console.error('Falhas adicionais na limpeza:', falhas.map(e=>e.message))
    else throw new AggregateError(falhas,'Falha ao encerrar conexões')
  }
}
