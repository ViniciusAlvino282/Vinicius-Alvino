import assert from 'node:assert/strict'
import { spawn } from 'node:child_process'
import { createHash, randomUUID } from 'node:crypto'
import { observarProcesso, encerrarProcesso } from './processos_homologacao_etapa15.mjs'
import { createInterface } from 'node:readline'
import { setTimeout as sleep } from 'node:timers/promises'

const db = process.argv[2]
const container = process.argv[3] || 'magika-postgres-auditoria'
if (process.argv[3]) {
  assert.match(container, /^magika-catalogo-[0-9a-f]{10}$/)
  assert.match(db ?? '', /^magika_concorrencia_[0-9a-f]{10}$/)
} else {
  assert.match(db ?? '', /^magika_mutacao_[0-9a-f]{8}$/)
}
const q = valor => "'" + String(valor).replaceAll("'", "''") + "'"
const tokens = new Map()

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
      for (const row of rows.flat()) registrarToken(row?.lease_token)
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


const grupo = 'a9000000-0000-4000-8000-000000000003'
const produto = 'a9000000-0000-4000-8000-000000000031'
const pn = '558155901234@s.whatsapp.net'
const a = conectar('A')
const b = conectar('B')
const w = randomUUID()
const rival = randomUUID()

async function fixture(conn) {
  const aluno = randomUUID()
  await ok(conn, "insert into public.alunos(id,nome,telefone) values(" + q(aluno) + ",'Fixture concorrencia de mutacao','+558155901234')")
  await ok(conn, "insert into public.participacoes_grupo(aluno_id,grupo_id,status) values(" + [aluno,grupo,'remocao_pendente'].map(q).join(',') + ')')
  const id = await ok(conn, "insert into public.operacoes_grupo_whatsapp(aluno_id,grupo_id,acao,status) values(" +
    [aluno,grupo,'remover','pendente'].map(q).join(',') + ') returning to_jsonb(id)')
  const claim = await ok(conn, 'select to_jsonb(r) from public.reivindicar_remocao_especifica_grupo_whatsapp(' + [w,id].map(q).join(',') + ',180) r')
  assert.equal(claim.operacao_id,id)
  return { aluno,id,token:claim.lease_token }
}
const fase = (op,etapa,worker=w) => 'select to_jsonb(public.transicionar_mutacao_whatsapp(' +
  [op.id,worker,op.token,etapa,pn].map(q).join(',') + '))'
const pagar = (op,ref) => 'select to_jsonb(p) from public.registrar_renovacao_acesso(' +
  [op.aluno,grupo,produto,'manual',ref,'aprovado'].map(q).join(',') + ') p'
const reivindicar = (id,worker) => "select coalesce(jsonb_agg(to_jsonb(r)),'[]') from public.reivindicar_inclusao_especifica_grupo_whatsapp(" +
  [worker,id].map(q).join(',') + ',240) r'
const estado = (conn,op) => ok(conn,"select jsonb_build_object('status',o.status,'iniciada',o.mutacao_inicio_em is not null," +
  "'revogada',o.mutacao_revogada_em is not null,'pagamento',o.mutacao_pagamento_conflitante,'compensacao',o.compensacao_operacao_id) from public.operacoes_grupo_whatsapp o where id="+q(op.id))
let erroPrincipal
try {
  for(const c of [a,b]){
    const info=await ok(c,"select jsonb_build_object('pid',pg_backend_pid(),'versao',current_setting('server_version'),'banco',current_database())")
    assert.match(info.versao,/^17\./)
    c.pid=info.pid
    await ok(c,"set statement_timeout='12s'")
    log('conexao',{ nome:c.nome,...info })
  }
  assert.notEqual(a.pid,b.pid)

  const primeiro=await fixture(a)
  await ok(a,'begin')
  assert.equal(await ok(a,fase(primeiro,'autorizar')),true)
  const outraAutorizacao=await comprovarContencao(a,b,fase(primeiro,'autorizar',rival))
  assert.deepEqual(outraAutorizacao.rows,[false])
  await ok(a,'begin')
  const pagA=await ok(a,pagar(primeiro,'AUD-CORRIDA-MUTACAO-A'))
  const marcador=await comprovarContencao(a,b,fase(primeiro,'iniciar'))
  assert.deepEqual(marcador.rows,[false])
  assert.deepEqual(await estado(a,primeiro),{status:'cancelada',iniciada:false,revogada:true,pagamento:pagA.pagamento_id,compensacao:null})

  const segundo=await fixture(a)
  const independente=await fixture(a)
  assert.equal(await ok(a,fase(segundo,'autorizar')),true)
  await ok(a,'begin')
  assert.equal(await ok(a,fase(segundo,'iniciar')),true)
  assert.equal(await ok(b,fase(independente,'autorizar')),true)
  log('aluno_independente_sem_bloqueio',{A:a.pid,B:b.pid})
  const pagB=await comprovarContencao(a,b,pagar(segundo,'AUD-CORRIDA-MUTACAO-B'))
  assert.equal(pagB.state,'00000')
  assert.deepEqual(await estado(a,segundo),{status:'processando',iniciada:true,revogada:false,pagamento:pagB.rows[0].pagamento_id,compensacao:null})
  const concessao=await ok(a,"select to_jsonb(id) from public.operacoes_grupo_whatsapp where pagamento_id="+q(pagB.rows[0].pagamento_id))
  assert.deepEqual(await ok(b,reivindicar(concessao,rival)),[])
  assert.equal(await ok(a,fase(segundo,'retorno')),true)
  const finalizar="select to_jsonb(public.finalizar_operacao_grupo_whatsapp("+
    [segundo.id,w,segundo.token,'indeterminada','Fixture concorrencia'].map(q).join(',')+",'{}'::jsonb,300))"
  assert.equal(await ok(a,finalizar),true)
  const agora=await ok(a,"select to_jsonb(clock_timestamp())")
  const evidencia={consulta_conclusiva:true,membro_encontrado:false,presenca:'ausente',motivo:'sem_correspondencia_na_lista_comparavel',
    aluno_id:segundo.aluno,grupo_jid:'120363790900000001@g.us',operacao_id:segundo.id,
    pn_sha256:createHash('sha256').update(pn).digest('hex'),consultado_em:agora}
  const reconciliar="select to_jsonb(public.reconciliar_remocao_grupo_whatsapp("+q(segundo.id)+",false,"+q(JSON.stringify(evidencia))+"::jsonb))"
  await ok(a,'begin')
  assert.equal(await ok(a,reconciliar),'concluida')
  assert.deepEqual((await comprovarContencao(a,b,reconciliar)).rows,['concluida'])
  assert.equal((await estado(a,segundo)).compensacao,concessao)
  const conta=await ok(a,'select to_jsonb(count(*)) from public.operacoes_grupo_whatsapp where compensacao_remocao_id='+q(segundo.id))
  assert.equal(conta,1)
  await ok(a,'begin')
  const comp=await ok(a,reivindicar(concessao,w))
  assert.equal(comp.length,1)
  assert.deepEqual((await comprovarContencao(a,b,reivindicar(concessao,rival))).rows,[[]])

  // A disputa usa o mesmo lock por aluno/grupo das RPCs reais.
  const alunoRe= randomUUID(), periodoRe=randomUUID(), remRe=randomUUID(), chaveRe=randomUUID()
  await ok(a,"insert into public.alunos(id,nome,telefone) values("+q(alunoRe)+",'Fixture reinsercao concorrente','+558155901235')")
  await ok(a,"insert into public.participacoes_grupo(aluno_id,grupo_id,status) values("+[alunoRe,grupo,'remocao_pendente'].map(q).join(',')+")")
  await ok(a,"insert into public.periodos_acesso(id,aluno_id,grupo_id,inicio_em,termina_em,status) values("+[periodoRe,alunoRe,grupo].map(q).join(",")+",now()-interval '1 day',now()+interval '2 days','ativo')")
  await ok(a,"insert into public.operacoes_grupo_whatsapp(id,aluno_id,grupo_id,acao,status) values("+[remRe,alunoRe,grupo,'remover','pendente'].map(q).join(",")+")")
  const periodoAntes=await ok(a,"select to_jsonb(p) from public.periodos_acesso p where id="+q(periodoRe))
  const solicitar=chave=>"select to_jsonb(r) from public.solicitar_reinsercao_grupo_whatsapp("+[alunoRe,grupo,periodoRe,chave].map(q).join(",")+") r"
  const remover="select coalesce(jsonb_agg(to_jsonb(r)),'[]') from public.reivindicar_remocao_especifica_grupo_whatsapp("+[rival,remRe].map(q).join(",")+",180) r"
  await ok(a,'begin')
  const reinsercao=await ok(a,solicitar(chaveRe))
  assert.equal(reinsercao.status,'pendente')
  const disputaRem=await comprovarContencao(a,b,remover)
  assert.equal(disputaRem.state,'00000')
  assert.deepEqual(disputaRem.rows,[[]])
  assert.equal((await estado(a,{id:remRe})).status,'cancelada')
  // Chaves distintas para o mesmo periodo devem convergir para a mesma operacao ativa.
  await ok(a,'begin')
  const repetida=await ok(a,solicitar(randomUUID()))
  assert.equal(repetida.operacao_id,reinsercao.operacao_id)
  const disputaRe=await comprovarContencao(a,b,solicitar(randomUUID()))
  assert.equal(disputaRe.state,'00000')
  assert.equal(disputaRe.rows[0].operacao_id,reinsercao.operacao_id)
  assert.equal(await ok(a,"select to_jsonb(count(*)) from public.operacoes_grupo_whatsapp where aluno_id="+q(alunoRe)+" and tipo_concessao='reinsercao'"),1)
  assert.deepEqual(await ok(b,"select to_jsonb(p) from public.periodos_acesso p where id="+q(periodoRe)),periodoAntes)
  // Remocao previamente reivindicada: uma vigencia restaurada nao libera reinsercao
  // enquanto a remocao estiver em processamento.
  const opBloqueada=await fixture(a)
  const periodoBloq=randomUUID()
  await ok(a,"insert into public.periodos_acesso(id,aluno_id,grupo_id,inicio_em,termina_em,status) values("+[periodoBloq,opBloqueada.aluno,grupo].map(q).join(",")+",now()-interval '1 day',now()+interval '2 days','ativo')")
  await ok(a,'begin')
  await ok(a,"select to_jsonb(pg_advisory_xact_lock(hashtextextended("+q(opBloqueada.aluno+":"+grupo)+",0)) is null)")
  const bloqueio=await comprovarContencao(a,b,"select to_jsonb(r) from public.solicitar_reinsercao_grupo_whatsapp("+[opBloqueada.aluno,grupo,periodoBloq,randomUUID()].map(q).join(",")+") r")
  assert.equal(bloqueio.state,'P0001')
  assert.equal(await ok(a,"select to_jsonb(count(*)) from public.operacoes_grupo_whatsapp where aluno_id="+q(opBloqueada.aluno)+" and tipo_concessao='reinsercao'"),0)
  assert.equal((await estado(a,opBloqueada)).status,'processando')
  log('OK_reinsercao_remocao',{disputas:3,reinsercoes:1,periodoPreservado:true,remocaoPendenteCancelada:true,remocaoProcessandoBloqueouReinsercao:true})

  // Caracterizacao do reagendamento e da exclusao de indeterminadas.
  // Nao declara aprovado um limite maximo que ainda nao existe no contrato.
  const idRe=reinsercao.operacao_id
  const lerTentativas=()=>ok(a,"select jsonb_build_object('status',status,'tentativas',tentativas,'agendada_para',agendada_para,'worker_id',worker_id,'lease_token',lease_token) from public.operacoes_grupo_whatsapp where id="+q(idRe))
  const primeiraTentativa=await ok(a,reivindicar(idRe,w))
  assert.equal(primeiraTentativa.length,1)
  assert.equal((await lerTentativas()).tentativas,1)
  const finalizarRe=(worker,token,status,segundos)=>"select to_jsonb(public.finalizar_operacao_grupo_whatsapp("+[idRe,worker,token,status,'Fixture tentativas'].map(q).join(',')+",'{}'::jsonb,"+segundos+"))"
  assert.equal(await ok(a,finalizarRe(w,primeiraTentativa[0].lease_token,'falha',300)),true)
  const falha=await lerTentativas()
  assert.equal(falha.status,'falha')
  assert.equal(falha.tentativas,1)
  assert.equal(falha.worker_id,null)
  assert.equal(falha.lease_token,null)
  assert.equal(await ok(b,"select to_jsonb(agendada_para > clock_timestamp()) from public.operacoes_grupo_whatsapp where id="+q(idRe)),true)
  assert.deepEqual(await ok(b,reivindicar(idRe,rival)),[])
  assert.deepEqual(await lerTentativas(),falha)
  // Avanca apenas o relogio da fixture persistida, sem espera artificial de 300s.
  await ok(a,"update public.operacoes_grupo_whatsapp set agendada_para=clock_timestamp()-interval '1 second' where id="+q(idRe))
  const segundaTentativa=await ok(b,reivindicar(idRe,rival))
  assert.equal(segundaTentativa.length,1)
  assert.notEqual(segundaTentativa[0].lease_token,primeiraTentativa[0].lease_token)
  assert.equal((await lerTentativas()).tentativas,2)
  const antesTokenAntigo=await lerTentativas()
  const tokenAntigo=await a.query(finalizarRe(w,primeiraTentativa[0].lease_token,'falha',0))
  assert.equal(tokenAntigo.state,'P0001')
  assert.deepEqual(await lerTentativas(),antesTokenAntigo)
  assert.equal(await ok(b,finalizarRe(rival,segundaTentativa[0].lease_token,'indeterminada',300)),true)
  const indeterminada=await lerTentativas()
  assert.equal(indeterminada.status,'indeterminada')
  assert.deepEqual(await ok(a,reivindicar(idRe,w)),[])
  assert.deepEqual(await lerTentativas(),indeterminada)
  assert.deepEqual(await ok(b,"select to_jsonb(p) from public.periodos_acesso p where id="+q(periodoRe)),periodoAntes)
  log('OK_reagendamento_tentativas',{tentativas:2,intervaloRespeitado:true,tokenAntigoRecusado:true,indeterminadaNaoReivindicada:true,limiteMaximo:'NAO_HOMOLOGADO'})
  log('resultado_final',{disputas:8,compensacoes:conta,reivindicacoesCompensacao:1,pagamentosAprovados:2})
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
