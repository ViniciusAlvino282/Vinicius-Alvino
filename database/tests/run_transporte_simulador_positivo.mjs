import assert from 'node:assert/strict'
import { spawn, spawnSync } from 'node:child_process'
import { randomBytes, randomUUID } from 'node:crypto'
import { once } from 'node:events'
import { readFileSync } from 'node:fs'
import { mkdtemp, rm, writeFile } from 'node:fs/promises'
import { createServer } from 'node:http'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { createInterface } from 'node:readline'
import { fileURLToPath } from 'node:url'
import { Client } from 'pg'
import { consumirNotificacoesSimuladas } from '../../src/notificacoesIntegracao.js'
import { validarComposicaoWorkers } from './composicao_workers_integracao.mjs'

const container = 'magika-postgres-auditoria'
const origem = 'magika_adaptador_b178e92c'
const banco = 'magika_adaptador_' + randomBytes(4).toString('hex')
const usuario = 'magika_login_auditoria_' + randomBytes(16).toString('hex')
const senha = randomBytes(32).toString('hex')
const token = randomBytes(32).toString('hex')

function sql(destino, consulta) {
  const r = spawnSync('docker', ['exec', '-i', container, 'psql', '-X', '-qAt',
    '-v', 'ON_ERROR_STOP=1', '-U', 'postgres', '-d', destino], {
    input: consulta, encoding: 'utf8', timeout: 30_000, windowsHide: true
  })
  if (r.status !== 0) throw new Error(`SQL local falhou: ${(r.stderr || r.error?.message || '').replaceAll(senha, '[redigido]')}`)
  return r.stdout.trim()
}

function executarFixture(arquivo) {
  sql(banco, `set magika.clone_transporte = '${banco}';\n` + readFileSync(new URL(arquivo, import.meta.url), 'utf8'))
  return JSON.parse(sql(banco, 'select dados from auditoria_transporte.contexto;'))
}

async function executarCliente(codigo, dados, codigoEsperado = 0) {
  const modulo = new URL('../../src/transporteWhatsAppSimulado.js', import.meta.url).href
  const processo = spawn(process.execPath, ['--input-type=module', '-e', `
    import assert from 'node:assert/strict'
    import { createInterface } from 'node:readline'
    import { criarTransporteWhatsAppSimulado } from ${JSON.stringify(modulo)}
    const entrada = createInterface({ input: process.stdin })
    const { value } = await entrada[Symbol.asyncIterator]().next()
    entrada.close()
    const { porta, token, execucao, fixture } = JSON.parse(value)
    const transporte = criarTransporteWhatsAppSimulado({ porta, token })
    ${codigo}
  `], { stdio: ['pipe', 'inherit', 'inherit'], env: {}, windowsHide: true })
  processo.stdin.end(JSON.stringify(dados) + '\n')
  const [resultado] = await once(processo, 'exit')
  assert.equal(resultado, codigoEsperado)
}

async function interromperInclusaoAntesDoCommit(conexao, operacao, administrador) {
  sql(banco, `
    create function auditoria_transporte.reter_efeito() returns trigger language plpgsql as $$
    begin
      if new.operacao_id='${operacao}'::uuid then
        perform pg_advisory_xact_lock(9147,22);
      end if;
      return new;
    end $$;
    create trigger reter_efeito after insert on integracao_privada.efeitos_mudanca_simulada
      for each row execute function auditoria_transporte.reter_efeito();
  `)
  const guardiao = spawn('docker', ['exec', '-i', container, 'psql', '-X', '-qAt',
    '-v', 'ON_ERROR_STOP=1', '-U', 'postgres', '-d', banco], {
    stdio: ['pipe', 'pipe', 'inherit'], windowsHide: true
  })
  const encerrado = once(guardiao, 'exit')
  const linhas = createInterface({ input: guardiao.stdout })
  try {
    const pronto = once(linhas, 'line')
    guardiao.stdin.write('begin; select pg_backend_pid() from pg_advisory_xact_lock(9147,22);\n')
    const [valor] = await Promise.race([pronto, encerrado])
    const bloqueador = Number(valor)
    assert.ok(bloqueador > 0, 'Backend da barreira indisponível.')
    const chamada = executarCliente(`
      await assert.rejects(transporte.alterar(execucao, fixture.operacao, 'adicionar'), /502/)
    `, { ...conexao, fixture: { operacao } })
    let observacao
    let reconciliacao
    // A consulta só libera a barreira depois de observar a dependência real entre backends.
    try {
      let bloqueado
      for (let tentativa = 0; tentativa < 16 && !bloqueado; tentativa++) {
        const pid = sql(banco, `select pid from pg_stat_activity where datname=current_database()
          and usename='${usuario}' and ${bloqueador}=any(pg_blocking_pids(pid));`)
        if (/^[0-9]+$/.test(pid)) bloqueado = Number(pid)
        else await new Promise(resolve => setTimeout(resolve, 60))
      }
      assert.ok(bloqueado, 'pg_blocking_pids não confirmou a espera do efeito.')
      observacao = executarCliente(`
        assert.deepEqual(await transporte.observar(execucao, fixture), { presenca: 'inconclusivo' })
      `, { ...conexao, fixture: operacao })
      const clienteAdmin = spawn('docker', ['exec','-i',container,'psql','-X','-qAt','-v',
        'ON_ERROR_STOP=1','-U','postgres','-d',banco], { stdio: ['pipe','pipe','inherit'], windowsHide: true })
      const resultadoAdmin = createInterface({ input: clienteAdmin.stdout })
      const linhaAdmin = resultadoAdmin[Symbol.asyncIterator]().next().then(({ value }) => [value])
      reconciliacao = Promise.all([linhaAdmin,once(clienteAdmin,'exit')])
      clienteAdmin.stdin.end(`set application_name='magika-reconciliacao-tardia';
        set statement_timeout='8s';
        set role magika_integracao;
        set request.jwt.claims='{"sub":"${administrador}","role":"magika_integracao"}';
        select public.reconciliar_inclusao_integracao('${conexao.execucao}','${operacao}',gen_random_uuid());
      `)
      let simultaneos = false
      for (let tentativa=0; tentativa<16 && !simultaneos; tentativa++) {
        simultaneos = sql(banco, `select count(*)=2 from pg_stat_activity where datname=current_database()
          and (usename='${usuario}' or application_name='magika-reconciliacao-tardia')
          and ${bloqueado}=any(pg_blocking_pids(pid));`) === 't'
        if (!simultaneos) await new Promise(resolve => setTimeout(resolve,60))
      }
      assert.ok(simultaneos,'Observação e reconciliação não aguardaram a mutação em andamento.')
      assert.equal(sql(banco, `select pg_terminate_backend(${bloqueado},3000)
        from pg_stat_activity where datname=current_database() and usename='${usuario}'
          and pid=${bloqueado} and ${bloqueador}=any(pg_blocking_pids(pid));`), 't')
      assert.equal(sql(banco, `select count(*) from integracao_privada.efeitos_mudanca_simulada
        where operacao_id='${operacao}';`), '0')
      const [[resultado],[codigo]] = await reconciliacao
      assert.equal(codigo,0)
      assert.equal(resultado,'operacao_nao_reconciliavel')
      await observacao
      assert.equal(sql(banco,`select status from public.operacoes_grupo_whatsapp where id='${operacao}';`),'processando')
      console.log('Interrupção antes do commit confirmada por pg_blocking_pids; efeito revertido.')
      console.log('Observação e reconciliação aguardaram o efeito possível; ausência de commit não liberou a operação.')
    } finally {
      guardiao.stdin.end('rollback;\n')
      await Promise.all([chamada,observacao,reconciliacao])
    }
  } finally {
    if (!guardiao.stdin.writableEnded) guardiao.stdin.end('rollback;\n')
    await encerrado
    sql(banco, 'drop trigger reter_efeito on integracao_privada.efeitos_mudanca_simulada; drop function auditoria_transporte.reter_efeito();')
  }
}

async function auditarBancos() {
  const bancos = JSON.parse(sql('postgres', `
    select coalesce(json_agg(datname order by datname),'[]')
      from pg_database where datallowconn and has_database_privilege('${usuario}',oid,'CONNECT');
  `))
  const resultados = []
  for (let indice = 0; indice < bancos.length; indice += 8) {
    const lote = await Promise.all(bancos.slice(indice, indice + 8).map(async database => {
      const cliente = new Client({
        host: '127.0.0.1', port: 55432, database, user: usuario, password: senha,
        connectionTimeoutMillis: 3000, statement_timeout: 3000, options: '-c default_transaction_read_only=on'
      })
      try {
        await cliente.connect()
        const { rows: [acl] } = await cliente.query(`
          select
            (select count(*)::int from pg_class c join pg_namespace n on n.oid=c.relnamespace
              where n.nspname not in ('pg_catalog','information_schema') and n.nspname not like 'pg_toast%'
                and has_schema_privilege(n.oid,'USAGE') and c.relkind in ('r','p','v','m','f')
                and has_table_privilege(c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE')) as tabelas,
            (select count(*)::int from pg_proc p join pg_namespace n on n.oid=p.pronamespace
              where n.nspname not in ('pg_catalog','information_schema')
                and has_schema_privilege(n.oid,'USAGE') and has_function_privilege(p.oid,'EXECUTE')) as rotinas
        `)
        return { banco: database, ...acl }
      } catch (erro) {
        return { banco: database, erro: erro.code ?? 'conexao_indisponivel' }
      } finally {
        await cliente.end()
      }
    }))
    resultados.push(...lote)
  }
  console.log('Auditoria de CONNECT e privilégios efetivos do login delegado por banco:')
  console.log(JSON.stringify(resultados))
  assert.equal(resultados.filter(r => r.erro).length, 0, 'Alguns bancos com ACL de CONNECT não puderam ser auditados.')
}

async function testarConsumidorNotificacoes(fixture) {
  const aluno = fixture.criacao[0].primeiro_aluno_id
  const notificacao = sql(banco, `
    insert into public.notificacoes(aluno_id,tipo,canal,status,chave_evento,mensagem,execucao_integracao_id)
      values ('${aluno}','mensagem_manual','whatsapp','pendente',gen_random_uuid()::text,'Fixture',
        '${fixture.execucao}') returning id;
  `)
  const autenticar = `set role magika_integracao;
    set request.jwt.claims = '{"sub":"${fixture.titular}","role":"magika_integracao"}';`
  const literalUuid = valor => {
    assert.match(valor, /^[a-f0-9-]{36}$/)
    return `'${valor}'::uuid`
  }
  const cliente = { async rpc(nome, params) {
    assert.equal(params.p_execucao_id, fixture.execucao)
    const escopo = literalUuid(params.p_execucao_id)
    if (nome === 'verificar_execucao_integracao') {
      return { data: sql(banco, `${autenticar} select public.verificar_execucao_integracao(${escopo});`) === 't' }
    }
    const worker = literalUuid(params.p_worker_id)
    if (nome === 'reivindicar_notificacoes_integracao') {
      assert.equal(params.p_limite, 50)
      return { data: JSON.parse(sql(banco, `${autenticar}
        select coalesce(json_agg(n),'[]') from public.reivindicar_notificacoes_integracao(${escopo},50,${worker}) n;
      `)) }
    }
    assert.equal(nome, 'transicionar_notificacao_integracao')
    assert.ok(['iniciar','retorno','confirmar'].includes(params.p_fase))
    const item = literalUuid(params.p_notificacao_id)
    const lease = literalUuid(params.p_lease_token)
    return { data: sql(banco, `${autenticar}
      select public.transicionar_notificacao_integracao(${escopo},${item},${worker},${lease},'${params.p_fase}');
    `) === 't' }
  } }
  const recibo = await consumirNotificacoesSimuladas({ cliente, execucaoId: fixture.execucao, limite: 50 })
  assert.ok(recibo.enviadas >= 1)
  assert.equal(recibo.interrompidas, 0)
  assert.equal(sql(banco, `select status||':'||id_externo from public.notificacoes
    where id=${literalUuid(notificacao)} and execucao_integracao_id='${fixture.execucao}';`),
  'enviada:mg-int-notificacao-' + notificacao)
  console.log('Consumidor JavaScript de notificações confirmou envio simulado por RPC sob claims locais.')
}

async function verificarDisputaDeInclusao(fixture) {
  const operacao = sql(banco, `select i.id from public.operacoes_grupo_whatsapp i
    join public.operacoes_criacao_grupo_whatsapp o on o.grupo_whatsapp_id=i.grupo_id
      and o.primeiro_aluno_id=i.aluno_id
    where o.id='${fixture.criacao[0].operacao_id}' and i.acao='adicionar' and i.status='pendente';`)
  assert.match(operacao, /^[0-9a-f-]{36}$/)
  function conexao(id) {
    const processo = spawn('docker', ['exec', '-i', container, 'psql', '-X', '-qAt',
      '-v', 'ON_ERROR_STOP=1', '-U', 'postgres', '-d', banco], {
      stdio: ['pipe', 'pipe', 'inherit'], windowsHide: true
    })
    const entrada = createInterface({ input: processo.stdout })
    const linhas = entrada[Symbol.asyncIterator]()
    const encerrado = once(processo, 'exit')
    processo.stdin.write(`
      begin;
      set local statement_timeout='8s';
      set local role magika_integracao;
      set local request.jwt.claims = '{"sub":"${id}","role":"magika_integracao"}';
      select pg_backend_pid();
    `)
    return { processo, linhas, encerrado }
  }
  const a = conexao(fixture.titular)
  const b = conexao(fixture.rival)
  const reivindicar = (sessao, worker) => sessao.processo.stdin.write(
    `select count(*) from public.reivindicar_inclusao_integracao('${fixture.execucao}','${worker}','${operacao}');\n`
  )
  try {
    const resultados = await Promise.all([a.linhas.next(), b.linhas.next()])
    const [pidA, pidB] = resultados.map(r => Number(r.value))
    assert.ok(pidA > 0 && pidB > 0 && pidA !== pidB)
    reivindicar(a, fixture.worker)
    assert.equal((await a.linhas.next()).value, '1')
    reivindicar(b, randomUUID())
    let esperou = false
    for (let tentativa = 0; tentativa < 16 && !esperou; tentativa++) {
      esperou = sql(banco, `select ${pidA}=any(pg_blocking_pids(${pidB}));`) === 't'
      if (!esperou) await new Promise(resolve => setTimeout(resolve, 60))
    }
    assert.ok(esperou, 'Segundo executor não esperou o commit do primeiro.')
    a.processo.stdin.end('commit;\n')
    assert.equal((await b.linhas.next()).value, '0')
    console.log('Dois executores disputaram a mesma inclusão. pg_blocking_pids confirmou espera e somente um lease.')
    return operacao
  } finally {
    for (const sessao of [a,b]) {
      if (!sessao.processo.stdin.writableEnded) sessao.processo.stdin.end('rollback;\n')
    }
    await Promise.all([a.encerrado,b.encerrado])
  }
}

async function revogarAntesDoMarcador(fixture, operacao) {
  const lease = sql(banco, `select lease_token from public.operacoes_grupo_whatsapp
    where id='${operacao}' and executor_integracao_lease_id='${fixture.titular}';`)
  assert.match(lease, /^[0-9a-f-]{36}$/)
  const pn = sql(banco, `select public.pn_cadastrado_elegivel(a.telefone)
    from public.alunos a join public.operacoes_grupo_whatsapp o on o.aluno_id=a.id where o.id='${operacao}';`)
  assert.match(pn, /^[1-9][0-9]{7,14}@s[.]whatsapp[.]net$/)
  const identidade = id => `set role magika_integracao;
    set request.jwt.claims = '{"sub":"${id}","role":"magika_integracao"}';\n`
  const transicao = fase => `select public.transicionar_inclusao_integracao('${fixture.execucao}',
    '${operacao}','${fixture.worker}','${lease}','${fase}','${pn}');\n`
  assert.equal(sql(banco, identidade(fixture.titular) + transicao('autorizar')), 't')
  function abrir(id) {
    const processo = spawn('docker', ['exec','-i',container,'psql','-X','-qAt','-U','postgres','-d',banco],
      { stdio: ['pipe','pipe','ignore'], windowsHide: true })
    const linhas = createInterface({ input: processo.stdout })[Symbol.asyncIterator]()
    const fim = once(processo,'exit')
    processo.stdin.write(identidade(id) + "set statement_timeout='8s'; select pg_backend_pid();\n")
    return { processo, linhas, fim }
  }
  const admin = abrir(fixture.administrador)
  const executor = abrir(fixture.titular)
  try {
    const resultados = await Promise.all([admin.linhas.next(),executor.linhas.next()])
    const [pidAdmin,pidExecutor] = resultados.map(r => Number(r.value))
    assert.ok(pidAdmin > 0 && pidExecutor > 0 && pidAdmin !== pidExecutor)
    admin.processo.stdin.write(`begin;
      select public.revogar_executor_integracao('${fixture.execucao}','${fixture.titular}','Fim do teste');\n`)
    assert.equal((await admin.linhas.next()).value,'t')
    executor.processo.stdin.write(transicao('iniciar') + '\\echo :SQLSTATE\n')
    let esperou = false
    for (let tentativa=0; tentativa<16 && !esperou; tentativa++) {
      esperou = sql(banco,`select ${pidAdmin}=any(pg_blocking_pids(${pidExecutor}));`) === 't'
      if (!esperou) await new Promise(resolve => setTimeout(resolve,60))
    }
    assert.ok(esperou,'Marcador não esperou a revogação.')
    admin.processo.stdin.end('commit;\n')
    assert.equal((await executor.linhas.next()).value,'42501')
    assert.equal(sql(banco,`select mutacao_inicio_em is null from public.operacoes_grupo_whatsapp where id='${operacao}';`),'t')
    console.log('Revogação após autorização e antes do marcador confirmada com pg_blocking_pids.')
  } finally {
    for (const sessao of [admin,executor]) {
      if (!sessao.processo.stdin.writableEnded) sessao.processo.stdin.end('rollback;\n')
    }
    await Promise.all([admin.fim,executor.fim])
  }
}

async function validarCorridasDeEncerramento(fixture, renovacoes) {
  const reivindicacao = renovacoes.find(r => r.cenario === 5)
  const marcador = renovacoes.find(r => r.cenario === 6)
  const retorno = renovacoes.find(r => r.cenario === 7)
  const identidade = id => `set role magika_integracao;
    set request.jwt.claims = '{"sub":"${id}","role":"magika_integracao"}';\n`
  function abrir(id) {
    const processo = spawn('docker',['exec','-i',container,'psql','-X','-qAt','-U','postgres','-d',banco],
      { stdio: ['pipe','pipe','ignore'], windowsHide: true })
    const linhas = createInterface({ input: processo.stdout })[Symbol.asyncIterator]()
    const fim = once(processo,'exit')
    processo.stdin.write(identidade(id) + "set statement_timeout='8s'; select pg_backend_pid();\n")
    return { processo, linhas, fim }
  }
  const admin = abrir(fixture.administrador)
  const rival = abrir(fixture.rival)
  const segundo = abrir(fixture.rival)
  const limpeza = abrir(fixture.administrador)
  try {
    const [pidAdmin,pidRival,pidSegundo,pidLimpeza] = (await Promise.all(
      [admin,rival,segundo,limpeza].map(s => s.linhas.next())
    )).map(r => Number(r.value))
    assert.ok(pidAdmin > 0 && pidRival > 0 && pidSegundo > 0 && pidLimpeza > 0)
    const efeito = JSON.parse(sql(banco,`set role magika_simulador;
      select integracao_privada.acionar_transporte_simulado('${fixture.execucao}','${fixture.rival}',
        'alterar','${retorno.operacao}','adicionar');`))
    assert.ok(efeito.eventoId)
    admin.processo.stdin.write(`begin;
      select public.revogar_executor_integracao('${fixture.execucao}','${fixture.rival}','Fixture retorno');\n`)
    assert.equal((await admin.linhas.next()).value,'t')
    const registrarRetorno = `select public.transicionar_inclusao_integracao('${fixture.execucao}',
      '${retorno.operacao}','${fixture.worker}','${retorno.lease}','retorno');\n`
    rival.processo.stdin.write(registrarRetorno)
    assert.equal((await rival.linhas.next()).value,'t')
    admin.processo.stdin.write("commit; select 'revogada';\n")
    assert.equal((await admin.linhas.next()).value,'revogada')
    rival.processo.stdin.write(registrarRetorno)
    assert.equal((await rival.linhas.next()).value,'t')
    assert.equal(sql(banco, `select mutacao_retorno_em is not null from public.operacoes_grupo_whatsapp
      where id='${retorno.operacao}' and executor_integracao_lease_id='${fixture.rival}';`),'t')
    console.log('Revogação após marcador preservou retorno concorrente e replay apenas do titular.')
    admin.processo.stdin.write(`
      select public.autorizar_executor_integracao('${fixture.execucao}','${fixture.rival}',clock_timestamp()+interval '15 minutes');
      begin; select public.solicitar_encerramento_integracao('${fixture.execucao}');\n`)
    assert.match((await admin.linhas.next()).value,/^[0-9a-f-]{36}$/)
    assert.equal((await admin.linhas.next()).value,'t')
    rival.processo.stdin.write(`select count(*) from public.reivindicar_inclusao_integracao(
      '${fixture.execucao}','${fixture.worker}','${reivindicacao.operacao}');\n\\echo :SQLSTATE\n`)
    segundo.processo.stdin.write(`select public.transicionar_inclusao_integracao('${fixture.execucao}',
      '${marcador.operacao}','${fixture.worker}','${marcador.lease}','iniciar','${marcador.pn}');\n\\echo :SQLSTATE\n`)
    limpeza.processo.stdin.write(`select public.limpar_fixture_integracao('${fixture.execucao}');\n`)
    let esperaram = false
    for (let tentativa=0; tentativa<16 && !esperaram; tentativa++) {
      esperaram = sql(banco,`
        with recursive espera(alvo,pid) as (
          select pid,pid from unnest(array[${pidRival},${pidSegundo},${pidLimpeza}]) pid
          union
          select e.alvo,b.pid from espera e cross join lateral unnest(pg_blocking_pids(e.pid)) b(pid)
        )
        select count(distinct alvo)=3 from espera where pid=${pidAdmin};`) === 't'
      if (!esperaram) await new Promise(resolve => setTimeout(resolve,60))
    }
    assert.ok(esperaram,'Reivindicação e marcador não esperaram o encerramento.')
    admin.processo.stdin.write('commit;\n')
    assert.deepEqual((await Promise.all([rival,segundo].map(s=>s.linhas.next()))).map(r=>r.value),['42501','42501'])
    const previa = JSON.parse((await limpeza.linhas.next()).value)
    assert.equal(previa.permitida,false)
    assert.ok(previa.bloqueios.mutacoes > 0)
    assert.equal(sql(banco,`select count(*)=2 from public.operacoes_grupo_whatsapp
      where mutacao_inicio_em is null and id in ('${marcador.operacao}','${reivindicacao.operacao}');`),'t')
    console.log('Encerramento bloqueou reivindicação e marcador concorrentes após espera comprovada.')
    console.log('Limpeza concorrente aguardou o encerramento e preservou operações ainda em processamento.')
  } finally {
    for (const sessao of [admin,rival,segundo,limpeza]) {
      if (!sessao.processo.stdin.writableEnded) sessao.processo.stdin.end('rollback;\n')
    }
    await Promise.all([admin.fim,rival.fim,segundo.fim,limpeza.fim])
  }
}

assert.equal(sql(origem, "select count(*) from pg_constraint where conname='integracao_bloqueada' and convalidated;"), '15')
sql('postgres', `create database ${banco} template ${origem};`)
let autoridade
let encerramento
let diretorioJournal
let loginCriado = false
try {
  sql(banco, readFileSync(new URL('../migrations/20261127231200_reconcilia_remocao_simulada.sql', import.meta.url), 'utf8'))
  sql(banco, readFileSync(new URL('../migrations/20261127234500_reconcilia_inclusao_simulada.sql', import.meta.url), 'utf8'))
  sql(banco, readFileSync(new URL('../migrations/20261127234600_reconcilia_criacao_simulada.sql', import.meta.url), 'utf8'))
  sql(banco, readFileSync(new URL('../migrations/20261127234700_verifica_identidade_pn_lid_simulada.sql', import.meta.url), 'utf8'))
  sql(banco, readFileSync(new URL('../migrations/20261128002200_autoriza_identidade_transporte_simulado.sql', import.meta.url), 'utf8'))
  sql(banco, readFileSync(new URL('../migrations/20261128010000_vincula_identidade_a_reconciliacao.sql', import.meta.url), 'utf8'))
  sql(banco, readFileSync(new URL('../migrations/20261128010500_ciclo_fixtures_integracao.sql', import.meta.url), 'utf8'))
  const fixture = executarFixture('./transporte_simulador_positivo.sql')
  sql('postgres', `begin;
    set local password_encryption='scram-sha-256';
    create role ${usuario} login noinherit nosuperuser nocreatedb nocreaterole noreplication nobypassrls password '${senha}';
    grant magika_simulador to ${usuario} with inherit true, set false, admin false;
    commit;`)
  loginCriado = true
  const servidor = fileURLToPath(new URL('../../src/servidorWhatsAppSimulado.js', import.meta.url))
  let saida
  async function iniciarAutoridade(credencial, execucaoId = fixture.execucao) {
    autoridade = spawn(process.execPath, [servidor], { stdio: ['pipe', 'pipe', 'inherit'], env: {}, windowsHide: true })
    encerramento = once(autoridade, 'exit')
    saida = createInterface({ input: autoridade.stdout })
    const disponivel = once(saida, 'line').then(([valor]) => Number(valor))
    autoridade.stdin.write(JSON.stringify({
      banco, usuario, senha, portaBanco: 55432, porta: 0, execucaoId,
      titularId: fixture.titular, token: credencial, expiraEm: Date.now() + 120_000
    }) + '\n')
    const porta = await Promise.race([
      disponivel,
      encerramento.then(() => { throw new Error('Autoridade encerrou antes de abrir a porta.') })
    ])
    return { porta, token: credencial, execucao: execucaoId }
  }
  let conexao = await iniciarAutoridade(token)
  const operacaoInterrompida = fixture.criacao[0].operacao_id
  const namespaceId = sql(banco,'select id from integracao_privada.namespace_simulacao;')
  diretorioJournal = await mkdtemp(join(tmpdir(), 'magika-fechamento-journal-'))
  const configJournal = { diretorio: diretorioJournal, chave: randomBytes(32).toString('hex'),
    ambiente: 'INTEGRACAO', execucaoId: fixture.execucao, namespaceId }
  const moduloJournal = new URL('../../src/journalCriacaoGrupo.js', import.meta.url).href
  const moduloAdaptador = new URL('../../src/whatsappSimuladoPersistente.js', import.meta.url).href
  const prepararJournal = `
    const { criarJournalCriacao } = await import(${JSON.stringify(moduloJournal)})
    const { criarAdaptadorWhatsAppSimulado } = await import(${JSON.stringify(moduloAdaptador)})
    const journal = criarJournalCriacao(fixture.config)
    const adaptador = criarAdaptadorWhatsAppSimulado({ execucaoId: execucao, conta: fixture.conta,
      transporte, localizarEfeito: () => fixture.efeito ?? null, journal })
  `
  const dadosJournal = { operacao: operacaoInterrompida, conta: fixture.conta, config: configJournal }
  let eventoPerdido
  let erroInterrupcao
  const intermediario = createServer(async (req, res) => {
    try {
      assert.equal(req.method, 'POST')
      assert.equal(req.url, `/${fixture.execucao}/criar/${operacaoInterrompida}`)
      const resposta = await fetch(`http://127.0.0.1:${conexao.porta}${req.url}`, {
        method: 'POST', headers: { authorization: req.headers.authorization },
        signal: AbortSignal.timeout(5000)
      })
      assert.ok(resposta.ok)
      eventoPerdido = await resposta.json()
    } catch (erro) {
      erroInterrupcao = erro
    } finally {
      res.destroy()
    }
  })
  intermediario.listen(0, '127.0.0.1')
  await once(intermediario, 'listening')
  let recuperado
  try {
    await executarCliente(`
      ${prepararJournal}
      await assert.rejects(adaptador.criarGrupo('',[],{ operacaoId: fixture.operacao }), { name: 'TypeError' })
      assert.equal(await journal.ler(fixture.operacao), null)
      process.exit(72)
    `, { ...conexao, porta: intermediario.address().port, fixture: dadosJournal }, 72)
    if (erroInterrupcao) throw erroInterrupcao
    recuperado = JSON.parse(sql(banco, `
      set role magika_integracao;
      set request.jwt.claims = '{"sub":"${fixture.titular}","role":"magika_integracao"}';
      select public.localizar_efeito_criacao_integracao('${fixture.execucao}','${operacaoInterrompida}');
    `))
    assert.equal(recuperado.eventoId, eventoPerdido.eventoId)
    assert.equal(recuperado.jid, eventoPerdido.jid)
    assert.equal(sql(banco, 'select count(*) from integracao_privada.efeitos_criacao_simulada;'), '1')
    console.log('Resposta interrompida após o commit. Evento e JID recuperados por leitura sem nova criação.')
  } finally {
    intermediario.closeAllConnections()
    await new Promise(resolve => intermediario.close(resolve))
  }
  autoridade.kill()
  await encerramento
  conexao = await iniciarAutoridade(randomBytes(32).toString('hex'))
  dadosJournal.efeito = recuperado
  await executarCliente(`
    ${prepararJournal}
    assert.equal((await adaptador.consultarGrupo(fixture.efeito.jid)).id, fixture.efeito.jid)
    assert.deepEqual(await adaptador.recuperarEfeito(fixture.operacao), fixture.efeito)
    process.exit(73)
  `, { ...conexao, fixture: dadosJournal }, 73)
  await executarCliente(`
    ${prepararJournal}
    assert.equal((await journal.ler(fixture.operacao)).eventoId, fixture.efeito.eventoId)
    assert.deepEqual(await adaptador.recuperarEfeito(fixture.operacao), fixture.efeito)
    const outro = criarJournalCriacao({ ...fixture.config, execucaoId: fixture.outroEscopo })
    assert.equal(await outro.ler(fixture.operacao), null)
    const producao = criarJournalCriacao({ diretorio: fixture.config.diretorio, ambiente: 'PRODUCAO', chave: fixture.config.chave })
    assert.equal(await producao.ler(fixture.operacao), null)
  `, { ...conexao, fixture: { ...dadosJournal, outroEscopo: fixture.outroEscopo } })
  await writeFile(join(diretorioJournal,'INTEGRACAO',namespaceId,fixture.execucao,operacaoInterrompida+'.json'),'{}')
  await executarCliente(`
    ${prepararJournal}
    await assert.rejects(adaptador.recuperarEfeito(fixture.operacao), /Integridade/)
  `, { ...conexao, fixture: dadosJournal })
  assert.equal(sql(banco, 'select count(*) from integracao_privada.efeitos_criacao_simulada;'), '1')
  console.log('Journal integrado: reinício da autoridade e executores, recuperação sem recriação e negativas verificadas.')
  await executarCliente(`
    for (const [indice, operacao] of fixture.operacoes.entries()) {
      const efeito = await transporte.criar(execucao, operacao)
      assert.ok(efeito.eventoId)
      assert.deepEqual(await transporte.criar(execucao, operacao), efeito)
      const grupo = await transporte.consultar(execucao, efeito.jid)
      assert.equal(grupo.id, 'mg-int-' + operacao + '@g.us')
      assert.equal(grupo.participants.length, indice + 2)
      assert.equal(grupo.participants.filter(p => p.admin === 'admin').length, 1)
    }
  `, { ...conexao, fixture: { operacoes: fixture.criacao.map(r => r.operacao_id) } })
  assert.equal(sql(banco, 'select count(*) from integracao_privada.efeitos_criacao_simulada;'), '2')
  sql(banco, `
    with participantes as (
      select distinct on (evento_id) evento_id,pn from integracao_privada.participantes_simulados
      where not administrador order by evento_id,pn
    ), vinculos as (
      select *, '99010000'||row_number() over(order by evento_id)||'@lid' as lid from participantes
    )
    update integracao_privada.participantes_simulados p set lid=v.lid
      from vinculos v where (p.evento_id,p.pn)=(v.evento_id,v.pn);
  `)
  await executarCliente(`
    for (const operacao of fixture) {
      const grupo = await transporte.consultar(execucao, 'mg-int-' + operacao + '@g.us')
      assert.ok(grupo.participants.some(p => p.lid))
      assert.ok((await transporte.observarCriacao(execucao, operacao)).observacaoId)
    }
  `, { ...conexao, fixture: fixture.criacao.map(r => r.operacao_id) })
  console.log('Criação individual e múltipla, consultas de grupos e replay validados.')

  const { inclusao, remocoes, participanteIncluido } = executarFixture('./transporte_simulador_mutacoes.sql')
  console.log('Reconciliação administrativa da criação individual e múltipla validada com replay.')
  await interromperInclusaoAntesDoCommit(conexao, inclusao, fixture.administrador)
  await executarCliente(`
    assert.ok((await transporte.alterar(execucao, fixture, 'adicionar')).eventoId)
  `, { ...conexao, fixture: inclusao })
  sql(banco, `
    update integracao_privada.participantes_simulados p set lid='990200001@lid'
      from integracao_privada.efeitos_mudanca_simulada e
      where e.operacao_id='${inclusao}' and (p.evento_id,p.pn)=(e.grupo_evento_id,e.pn);
  `)
  await executarCliente(`
    for (const [operacao, acao, presenca] of [
      [fixture.inclusao, 'adicionar', 'presente'],
      ...fixture.remocoes.map(r => [r.operacao, 'remover', 'ausente'])
    ]) {
      const efeito = await transporte.alterar(execucao, operacao, acao)
      assert.ok(efeito.eventoId)
      assert.deepEqual(await transporte.alterar(execucao, operacao, acao), efeito)
      const observacao = await transporte.observar(execucao, operacao)
      assert.equal(observacao.eventoId, efeito.eventoId)
      assert.equal(observacao.presenca, presenca)
      assert.ok(observacao.observacaoId)
      if (acao === 'remover') {
        const atual = await transporte.observar(execucao, operacao)
        assert.equal(atual.presenca, presenca)
        assert.notEqual(atual.observacaoId, observacao.observacaoId)
      }
    }
    const grupo = await transporte.consultar(execucao, fixture.jid)
    assert.ok(grupo.participants.some(p => p.phoneNumber === fixture.participanteIncluido))
    const grupoRemocao = await transporte.consultar(execucao, fixture.jidRemocao)
    assert.ok(grupoRemocao.participants.every(p => !fixture.remocoes.some(r => r.pn === p.phoneNumber)))
  `, { ...conexao, fixture: { inclusao, remocoes: remocoes.map(({ operacao, pn }) => ({ operacao, pn })), participanteIncluido,
    jid: `mg-int-${fixture.criacao[0].operacao_id}@g.us`,
    jidRemocao: `mg-int-${fixture.criacao[1].operacao_id}@g.us` } })
  assert.equal(sql(banco, `
    select distinct e.id,e.acao || ':' || o.presenca as resultado from integracao_privada.efeitos_mudanca_simulada e
      join integracao_privada.observacoes_simuladas o on o.efeito_id=e.id;
  `).split('\n').map(linha => linha.split('|')[1]).sort().join('\n'), 'adicionar:presente\nremover:ausente\nremover:ausente')
  console.log('Inclusão, remoção, replay e observações persistidas validados.')
  const { compensacoes } = executarFixture('./transporte_simulador_reconciliacao.sql')
  await executarCliente(`
    for (const { compensacao } of fixture) {
      const efeito = await transporte.alterar(execucao, compensacao, 'adicionar')
      assert.deepEqual(await transporte.alterar(execucao, compensacao, 'adicionar'), efeito)
      const observacao = await transporte.observar(execucao, compensacao)
      assert.equal(observacao.eventoId, efeito.eventoId)
      assert.equal(observacao.presenca, 'presente')
    }
  `, { ...conexao, fixture: compensacoes.map(({ compensacao }) => ({ compensacao })) })
  executarFixture('./transporte_simulador_compensacao.sql')
  executarFixture('./transporte_simulador_identidade.sql')
  const { renovacoes } = executarFixture('./transporte_simulador_renovacoes.sql')
  await executarCliente(`
    for (const operacao of fixture) {
      const efeito = await transporte.alterar(execucao, operacao, 'adicionar')
      assert.equal((await transporte.observar(execucao, operacao)).eventoId, efeito.eventoId)
    }
  `, { ...conexao, fixture: renovacoes.filter(r => r.cenario < 5).map(r => r.operacao) })
  executarFixture('./transporte_simulador_reconciliacao_renovacoes.sql')
  console.log('Renovação com base vigente, base vencendo, sucessor e cadeia expirada exercitadas por transporte e RPC.')
  console.log('Identidade PN/LID comprovada e recusas de vínculo ausente, divergente, ambíguo ou de outro escopo validadas.')
  console.log('Reconciliação administrativa de remoção e compensações de pagamento e reinserção validadas.')
  await testarConsumidorNotificacoes(fixture)
  const operacaoDisputada = await verificarDisputaDeInclusao(fixture)
  const novoToken = randomBytes(32).toString('hex')
  const rotacionada = once(saida, 'line')
  autoridade.stdin.write(JSON.stringify({ acao: 'rotacionar', token: novoToken, expiraEm: Date.now() + 60_000 }) + '\n')
  assert.deepEqual(await Promise.race([rotacionada, encerramento]), ['credencial atualizada'])
  const jid = `mg-int-${fixture.criacao[0].operacao_id}@g.us`
  await executarCliente(`
    await assert.rejects(transporte.consultar(execucao, fixture.jid), /401/)
  `, { ...conexao, fixture: { jid } })
  await executarCliente(`
    assert.equal((await transporte.consultar(execucao, fixture.jid)).id, fixture.jid)
  `, { ...conexao, token: novoToken, fixture: { jid } })
  console.log('Origem TCP observada pelo PostgreSQL para o login delegado:', sql(banco, `
    select distinct host(client_addr) from pg_stat_activity where datname=current_database() and usename='${usuario}';
  `))
  await revogarAntesDoMarcador(fixture, operacaoDisputada)
  await executarCliente(`
    await assert.rejects(transporte.consultar(execucao, fixture.jid), /502/)
  `, { ...conexao, token: novoToken, fixture: { jid } })
  const observacaoAdministrativa = JSON.parse(sql(banco, `
    set role magika_simulador;
    select integracao_privada.acionar_transporte_simulado('${fixture.execucao}','${fixture.administrador}',
      'observar','${inclusao}',null);
  `))
  assert.equal(observacaoAdministrativa.presenca, 'presente')
  console.log('Rotação e revogação persistida confirmadas; autoridade ainda emite prova administrativa.')
  await validarCorridasDeEncerramento(fixture, renovacoes)
  executarFixture('./transporte_simulador_ciclo.sql')
  console.log('Provisionamento, prévia, encerramento e limpeza restrita validados; evidência indeterminada preservada.')
  autoridade.kill()
  await encerramento
  await validarComposicaoWorkers({
    consulta: texto => sql(banco,texto), administrador: fixture.administrador, titular: fixture.titular,
    diretorio: diretorioJournal, iniciar: execucaoId => iniciarAutoridade(randomBytes(32).toString('hex'),execucaoId),
    encerrar: async () => { autoridade.kill(); await encerramento }
  })
  await auditarBancos()
} finally {
  if (diretorioJournal) await rm(diretorioJournal, { recursive: true, force: true })
  if (autoridade) {
    autoridade.kill()
    await encerramento
  }
  if (loginCriado) {
    const conexoes = sql('postgres', `select count(*) from pg_stat_activity where usename='${usuario}';`)
    assert.equal(conexoes, '0')
    sql('postgres', `drop role ${usuario};`)
  }
  sql('postgres', `drop database ${banco};`)
  assert.equal(sql(origem, "select count(*) from pg_constraint where conname='integracao_bloqueada' and convalidated;"), '15')
  console.log('Clone temporário removido e 15 constraints conferidas no banco de referência.')
}
