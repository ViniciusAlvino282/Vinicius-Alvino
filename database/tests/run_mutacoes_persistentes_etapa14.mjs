import assert from 'node:assert/strict'
import { fork, spawnSync } from 'node:child_process'
import { randomBytes, randomUUID } from 'node:crypto'
import { once } from 'node:events'
import { readFileSync } from 'node:fs'
import { mkdtemp, rm } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { fileURLToPath } from 'node:url'
import { hashPnMutacao } from '../../src/mutacaoWhatsApp.js'

const container = 'magika-mutacao-etapa14-' + randomBytes(5).toString('hex')
const banco = 'magika_mutacao_etapa14_' + randomBytes(5).toString('hex')
const loader = new URL('./loader_recuperacao_hibrida.mjs', import.meta.url).href
const raiz = new URL('../../', import.meta.url)
const pn = '558170000101@s.whatsapp.net'
const bot = '558170000199@s.whatsapp.net'
let sequenciaGrupo = 0
const literal = v => v === null ? 'null' : typeof v === 'number' || typeof v === 'boolean' ? String(v)
  : "'" + (typeof v === 'string' ? v : JSON.stringify(v)).replaceAll("'", "''") + "'"

function comandoDocker(args, input) {
  const r = spawnSync('docker', args, {input,encoding:'utf8',timeout:30_000})
  if (r.status !== 0) throw new Error(r.stderr || r.error?.message || 'Docker falhou')
  return r.stdout.trim()
}

function docker(args, input) {
  return comandoDocker(['exec','-i',container,...args],input)
}

function sql(texto, db = banco) {
  return docker(['psql','-XAtq','-v','ON_ERROR_STOP=1','-U','postgres','-d',db], texto)
}

const rpcTabelas = new Set(['reivindicar_inclusao_especifica_grupo_whatsapp','reivindicar_remocao_especifica_grupo_whatsapp',
  'confirmar_inclusao_grupo_whatsapp'])
const rpcEscalares = new Set(['transicionar_mutacao_whatsapp','validar_primeira_concessao_antes_mutacao_whatsapp',
  'confirmar_remocao_grupo_whatsapp','finalizar_operacao_grupo_whatsapp',
  'reconciliar_inclusao_grupo_whatsapp','reconciliar_remocao_grupo_whatsapp'])

function rpc(nome, args) {
  assert.ok(rpcTabelas.has(nome) || rpcEscalares.has(nome), nome)
  const argumentos = Object.entries(args).map(([chave,v]) => {
    assert.match(chave,/^p_[a-z_]+$/)
    return chave + ' => ' + literal(v)
  }).join(',')
  const chamada = 'public.'+nome+'('+argumentos+')'
  const consulta = rpcTabelas.has(nome) ? "select coalesce(json_agg(x),'[]') from "+chamada+" x;"
    : "select coalesce(to_jsonb("+chamada+"),'null'::jsonb);"
  return JSON.parse(sql('set role service_role; '+consulta))
}

function montarFixture(acao) {
  const curso = randomUUID(), turma = randomUUID(), produto = randomUUID()
  const aluno = randomUUID(), matricula = randomUUID(), grupoId = randomUUID(), operacao = randomUUID()
  const jid = '120363789100' + String(++sequenciaGrupo).padStart(3,'0') + '@g.us'
  sql(`
    begin;
    insert into public.cursos(id,nome,formato) values('${curso}','Curso fixture','turma');
    insert into public.turmas(id,curso_id,nome,data_inicio,data_fim,status,inicio_em,fuso_horario)
      values('${turma}','${curso}','Turma fixture',current_date+1,current_date+31,'planejada',now()+interval '1 day','America/Recife');
    insert into public.produtos(id,curso_id,turma_id,nome,tipo,preco,duracao_dias)
      values('${produto}','${curso}','${turma}','Produto fixture','matricula_turma',10,30);
    insert into public.alunos(id,nome,telefone) values('${aluno}','Aluno fixture','+558170000101');
    insert into public.matriculas(id,aluno_id,curso_id,turma_id,produto_id,status)
      values('${matricula}','${aluno}','${curso}','${turma}','${produto}','solicitada');
    insert into public.grupos_whatsapp(id,nome,whatsapp_group_id,ativo,autorizado,disponivel_no_whatsapp,modo_operacao)
      values('${grupoId}','Grupo fixture','${jid}',true,true,true,'operacao_controlada');
    insert into public.turmas_grupos_whatsapp(turma_id,grupo_whatsapp_id,ativo) values('${turma}','${grupoId}',true);
    ${acao === 'remover'
      ? `insert into public.participacoes_grupo(aluno_id,grupo_id,status,entrou_em)
           values('${aluno}','${grupoId}','remocao_pendente',now()-interval '1 day');
         insert into public.operacoes_grupo_whatsapp(id,aluno_id,grupo_id,acao,status,tipo_concessao)
           values('${operacao}','${aluno}','${grupoId}','remover','pendente','primeira_concessao');`
      : `with pg as (
           insert into public.pagamentos(aluno_id,produto_id,matricula_id,valor,status,provedor,duracao_dias_contratada,pago_em)
              values('${aluno}','${produto}','${matricula}',10,'aprovado','manual',30,now()) returning id
         )
         insert into public.operacoes_grupo_whatsapp(id,aluno_id,grupo_id,matricula_id,pagamento_id,acao,status,tipo_concessao)
           select '${operacao}','${aluno}','${grupoId}','${matricula}',pg.id,'adicionar','pendente','primeira_concessao'
           from pg where not exists (select 1 from public.operacoes_grupo_whatsapp where aluno_id='${aluno}' and acao='adicionar');`}
    commit;
  `)
  const id = sql(`select id from public.operacoes_grupo_whatsapp where aluno_id='${aluno}' and acao='${acao}';`)
  assert.match(id,/^[0-9a-f-]{36}$/)
  return {id,aluno,jid,acao,presente: acao === 'remover',chamadas:0,efeitos:0,fases:[]}
}

const filhos = new Set()
const erros = []
let pasta

async function worker(f, parar) {
  const inclusao = f.acao === 'adicionar'
  const arquivo = inclusao ? 'workerInclusaoGrupos.js' : 'workerGrupos.js'
  const prefixo = inclusao ? 'WORKER_INCLUSAO' : 'WORKER_GRUPOS'
  const processo = fork(fileURLToPath(new URL('src/'+arquivo,raiz)), [], {
    execArgv:['--import',loader], stdio:['ignore','pipe','pipe','ipc'], windowsHide:true,
    env:{MAGIKA_TESTE_CLI:'SIM', WA_AUTH_DIR:pasta,WA_DEDICADO_CONFIRMADO:'SIM', WA_CONTA_AUTORIZADA:bot,
      WORKER_CONFIRMA_PRODUCAO:'SIM',SUPABASE_URL:'http://127.0.0.1:1',SUPABASE_SECRET_KEY:'fixture-local',
      [prefixo+'_MODE']:'PRODUCAO',[prefixo+'_OPERACAO_ID']:f.id,
      [prefixo+(inclusao ? '_CONFIRMA_ADICAO' : '_CONFIRMA_REMOCAO')]:'SIM'}
  })
  filhos.add(processo)
  let checkpoint = false
  let falha
  let saida = ''
  let ultimoPedido
  const responder = resposta => processo.send(resposta, erro => {
    if (erro && !checkpoint) { falha = erro; processo.kill('SIGKILL') }
  })
  processo.stdout.on('data',d => { saida += d })
  processo.stderr.on('data',d => { saida += d })
  const timeout = setTimeout(() => { falha = new Error('Timeout do worker'); processo.kill('SIGKILL') },45_000)
  const interromper = () => { checkpoint = true; processo.kill('SIGKILL') }
  processo.on('message', msg => {
    try {
      timeout.refresh()
      ultimoPedido = msg.nome ?? msg.tipo
      if (msg.tipo === 'rpc') {
        const data = rpc(msg.nome,msg.args)
        if (msg.nome === 'transicionar_mutacao_whatsapp' && data === true) f.fases.push(msg.args.p_fase)
        if (parar === 'reserva' && rpcTabelas.has(msg.nome) && msg.nome.startsWith('reivindicar') && data.length) return interromper()
        if (parar === 'retorno' && msg.args.p_fase === 'retorno' && data === true) return interromper()
        responder({data})
      } else if (msg.tipo === 'select') {
        assert.ok(['grupos_whatsapp','alunos','participacoes_grupo','periodos_acesso','operacoes_grupo_whatsapp'].includes(msg.tabela))
        assert.match(msg.colunas,/^[a-z_,\s]+$/)
        const filtros = msg.filtros.map(([op,coluna,v]) => {
          assert.match(coluna,/^[a-z_]+$/)
          if (op === 'in') return coluna+' in ('+v.map(literal).join(',')+')'
          assert.ok(op === 'eq' || op === 'gt')
          return coluna+(op === 'eq' ? '=' : '>')+literal(v)
        })
        const agregado = msg.lista ? "coalesce(json_agg(x),'[]')" : "coalesce(json_agg(x)->0,'null')"
        const data = JSON.parse(sql('set role service_role; select '+agregado+' from (select '+
          msg.colunas+' from public.'+msg.tabela+' where '+filtros.join(' and ')+' limit 1) x;'))
        responder({data})
      } else if (msg.tipo === 'metadata') {
        assert.equal(msg.id,f.jid)
        const participants = [{id:bot,admin:'admin'}]
        if (f.presente) participants.push({id:pn})
        responder({id:f.jid,addressingMode:'pn',size:participants.length,participants})
      } else {
        assert.equal(msg.tipo,'mutar')
        assert.equal(msg.id,f.jid)
        assert.equal(msg.acao,inclusao ? 'add' : 'remove')
        assert.deepEqual(msg.participantes,[pn])
        f.chamadas++
        if (parar === 'durante') return interromper()
        f.presente = inclusao
        f.efeitos++
        if (parar === 'aplicada') return interromper()
        responder([{jid:pn,status:'200'}])
      }
    } catch (erro) {
      falha = erro
      processo.kill('SIGKILL')
    }
  })
  try {
    const [codigo] = await once(processo,'close')
    if (falha) throw new Error(ultimoPedido+': '+falha.message+'\n'+saida,{cause:falha})
    if (parar) assert.ok(checkpoint,'Checkpoint não atingido: '+saida)
    else assert.equal(codigo,0,saida)
    assert.equal(processo.connected,false)
    assert.equal(processo.channel,null)
    assert.throws(() => process.kill(processo.pid,0), {code:'ESRCH'})
    assert.equal(processo.stdout.destroyed,true)
    assert.equal(processo.stderr.destroyed,true)
  } finally {
    clearTimeout(timeout)
    filhos.delete(processo)
  }
}

function estado(f) {
  return JSON.parse(sql(`select json_build_object('status',status,'lease',lease_token is not null,
    'inicio',mutacao_inicio_em is not null,'retorno',mutacao_retorno_em is not null,
    'reconciliada',mutacao_reconciliada_em is not null,'periodos',
    (select count(*) from public.periodos_acesso p where p.aluno_id=o.aluno_id and p.grupo_id=o.grupo_id))
    from public.operacoes_grupo_whatsapp o where id='${f.id}';`))
}

function reconciliar(f) {
  return rpc(f.acao === 'adicionar' ? 'reconciliar_inclusao_grupo_whatsapp' : 'reconciliar_remocao_grupo_whatsapp',{
    p_operacao_id:f.id,p_membro_encontrado:f.presente,p_resultado_consulta:{
      operacao_id:f.id,aluno_id:f.aluno,grupo_jid:f.jid,consulta_conclusiva:true,membro_encontrado:f.presente,
      presenca:f.presente ? 'presente' : 'ausente',
      motivo:f.presente ? 'identificador_confirmado_no_modo_do_grupo' : 'sem_correspondencia_na_lista_comparavel',
      pn_sha256:hashPnMutacao(pn),consultado_em:sql("select clock_timestamp();")
    }
  })
}

async function cenario(acao,ponto) {
  const f = montarFixture(acao)
  await worker(f,ponto)
  const antes = estado(f)
  assert.equal(antes.inicio,ponto !== 'reserva')
  assert.equal(antes.retorno,ponto === 'retorno')
  assert.deepEqual(f.fases,ponto === 'reserva' ? [] : ponto === 'retorno' ? ['autorizar','iniciar','retorno'] : ['autorizar','iniciar'])
  const contagem = [f.chamadas,f.efeitos]
  await worker(f)
  assert.deepEqual([f.chamadas,f.efeitos],contagem,'Não pode haver repetição enquanto o lease estiver vigente.')
  sql(`update public.operacoes_grupo_whatsapp set lease_expires_at=clock_timestamp()-interval '1 second'
    where id='${f.id}' and lease_token is not null;`)
  await worker(f)
  const depois = estado(f)
  assert.equal(depois.lease,false)
  if (ponto === 'reserva') {
    assert.deepEqual([f.chamadas,f.efeitos],[1,1])
    assert.equal(depois.status,'concluida')
    assert.equal(depois.retorno,true)
  } else {
    assert.deepEqual([f.chamadas,f.efeitos],contagem)
    assert.deepEqual(contagem,[1,ponto === 'durante' ? 0 : 1])
    assert.equal(depois.status,'indeterminada')
    const esperado = ponto === 'retorno' ? 'concluida' : 'indeterminada'
    assert.equal(reconciliar(f),esperado)
    assert.equal(reconciliar(f),esperado)
    assert.equal(estado(f).reconciliada,ponto === 'retorno')
  }
  const final = estado(f)
  assert.equal(final.periodos,acao === 'adicionar' && final.status === 'concluida' ? 1 : 0)
  console.log('PASSOU',acao,ponto,final.status,'chamadas='+f.chamadas,'efeitos='+f.efeitos)
}

pasta = await mkdtemp(join(tmpdir(),'magika-mutacao-etapa14-'))
let criado = false
try {
  comandoDocker(['run','--detach','--rm','--network','none','--name',container,
    '-e','POSTGRES_HOST_AUTH_METHOD=trust','postgres:17'])
  criado = true
  for (let i = 0; ; i++) {
    try { docker(['pg_isready','-h','127.0.0.1','-U','postgres']); break } catch (erro) {
      if (i === 40) throw erro
      await new Promise(resolve => setTimeout(resolve,250))
    }
  }
  docker(['createdb','-U','postgres',banco])
  const ler = caminho => readFileSync(new URL(caminho,import.meta.url),'utf8')
  const migrations = [...ler('./run_regressao_local.ps1').matchAll(/Join-Path \$migrationDir "([^"]+)"/g)].map(m => '../migrations/'+m[1])
  for (const arquivo of ['./bootstrap_auth_integracao_local.sql','./schema_base_supabase.sql','./patch_indices_17211011.sql',...migrations]) {
    sql(ler(arquivo))
  }
  sql('alter role service_role bypassrls;')
  for (const acao of ['adicionar','remover']) {
    for (const ponto of ['reserva','durante','aplicada','retorno']) {
      try { await cenario(acao,ponto) } catch (erro) {
        erros.push(new Error(acao+' '+ponto+': '+erro.message,{cause:erro}))
      }
    }
  }
  assert.equal(filhos.size,0)
  const contarSessoes = () => sql('select count(*) from pg_stat_activity where datname=current_database() and pid<>pg_backend_pid();')
  let sessoes = contarSessoes()
  for (let tentativa = 0; sessoes !== '0' && tentativa < 12; tentativa++) {
    await new Promise(resolve => setTimeout(resolve,250))
    sessoes = contarSessoes()
  }
  assert.equal(sessoes,'0','Sess?es PostgreSQL do ensaio permaneceram ativas.')
  console.log('Zero filhos, pipes IPC abertos ou sessões PostgreSQL do ensaio.')
  if (erros.length) throw new AggregateError(erros,'Falhas do ensaio persistente')
} finally {
  try {
    if (criado) {
      comandoDocker(['stop',container])
      const restantes = comandoDocker(['ps','-a','--format','{{.Names}}']).split(/\r?\n/)
      assert.ok(!restantes.includes(container))
      console.log('Container sem interface de rede removido.')
    }
  } finally {
    await rm(pasta,{recursive:true})
  }
}
