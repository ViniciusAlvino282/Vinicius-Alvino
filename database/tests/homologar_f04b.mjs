import { randomBytes, randomUUID } from 'node:crypto'
import { spawnSync } from 'node:child_process'
import { mkdir, readFile, readdir, realpath, writeFile } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { createInterface } from 'node:readline/promises'
import { pathToFileURL } from 'node:url'
import { createWhatsApp } from '../../src/whatsapp.js'
import { normalizarTelefone } from '../../src/baileysGrupos.js'
import { classificarParticipantesIniciais, createBaileysGroupCreationAdapter } from '../../src/baileysCriacaoGrupo.js'
import { executarCriacaoGrupo } from '../../src/fluxoCriacaoGrupo.js'
import { createSupabaseGroupCreationRepository } from '../../src/repositorioCriacaoGrupo.js'
import { criarCorrelacaoOperacional } from '../../src/correlacaoCriacaoGrupo.js'
import { autenticarWorkerOperacional, clienteRpcWorkerOperacional, encerrarClienteWorkerOperacional } from '../../src/autenticacaoWorkerOperacional.js'

function exigir(condicao, mensagem) {
  if (!condicao) throw new Error(mensagem)
}

function docker(args, input) {
  const r = spawnSync('docker', args, { input, encoding: 'utf8', timeout: 30000 })
  exigir(r.status === 0, 'Docker/SQL indisponível ou rejeitou a etapa.')
  return r.stdout.trim()
}

const somentePreflight = process.argv[2] === '--preflight'
const turmaAnterior = 'b858cea0-433e-43d0-b244-efe0fc4985f7'

export async function localizarSessaoF04() {
  const controle = 'C:/Projetos/Magika-CRM/logs/F04-B-controle-1d9943a2b2'
  const labAnterior = join(tmpdir(), 'magika-appsmith-backend-h1-k3HAHE')
  const authDir = await realpath(join(labAnterior, 'wa-d0160a1b-e5c8-4d3c-9615-67d46d438a4c'))
  const pastaJournal = join(labAnterior, 'retomada-b4069849-e567-4c22-9f00-3d3f4158f09a', 'journal-criacao', 'PRODUCAO')
  const arquivos = (await readdir(pastaJournal)).filter(nome => /^[0-9a-f-]{36}\.json$/.test(nome))
  exigir(arquivos.length === 1, 'O journal F04 anterior não identifica um único grupo.')
  const { conteudo } = JSON.parse(await readFile(join(pastaJournal, arquivos[0]), 'utf8'))
  const { jid: anterior, conta } = JSON.parse(conteudo)
  const bot = normalizarTelefone(conta)
  const sessao = JSON.parse(await readFile(join(authDir, 'creds.json'), 'utf8'))
  exigir(/^\d+(?:-\d+)?@g\.us$/.test(anterior) && bot && normalizarTelefone(sessao.me?.id) === bot,
    'Grupo anterior ou sessão autenticada divergem do journal F04.')
  return { controle, authDir, anterior, bot }
}

async function entradas() {
  exigir(somentePreflight || process.stdin.isTTY, 'Execute em PowerShell interativo.')
  const sessao = await localizarSessaoF04()
  if (somentePreflight) return sessao
  const { bot } = sessao
  const rl = createInterface({ input: process.stdin, output: process.stdout })
  try {
    const ler = async mensagem => (await rl.question(mensagem)).trim().replace(/^"|"$/g, '')
    const telefones = []
    for (let i = 1; i <= 3; i++) telefones.push(normalizarTelefone(await ler(`[INFO] Informe o número WhatsApp do aluno ${i}, com código do país e DDD: `)))
    exigir(bot && telefones.every(Boolean) && new Set([bot, ...telefones]).size === 4, 'Informe quatro números válidos e distintos.')
    exigir(await ler('[ATENÇÃO] Confirme o laboratório descartável, a conta de teste, o consentimento dos três participantes e a autorização temporária vigente. Digite AUTORIZO F04-B: ') === 'AUTORIZO F04-B',
      '[BLOQUEADO] F04-B sem autorização confirmada.')
    return { ...sessao, telefones }
  } finally {
    rl.close()
  }
}

async function executar() {
  console.log('[INFO] Magika CRM | Laboratório descartável | Grupos WhatsApp | F04-B — criação de grupo por turma')
  const { controle, authDir, anterior, bot, telefones } = await entradas()
  let etapa = 'validação do laboratório'
  let wa, cliente, pasta
  const evidencia = { ensaio: 'F04-B', estado: 'NO-GO', groupCreate: 0 }
  try {
    const { arquivo, gateway, container, database } = JSON.parse(await readFile(join(controle, 'pronto.json'), 'utf8'))
    exigir(/^magika-catalogo-[a-f0-9]{10}$/.test(container) &&
      /^magika_concorrencia_[a-f0-9]{10}$/.test(database), 'Catálogo fora do laboratório descartável.')
    const fixture = JSON.parse(await readFile(arquivo, 'utf8'))
    const api = /^http:\/\/(magika-app-h1-([a-f0-9]{10})-api)$/.exec(fixture.url)
    const config = fixture.workersLab?.criacao
    exigir(api && config?.SUPABASE_URL === gateway && fixture.host === gateway &&
      /^http:\/\/127\.0\.0\.1:\d+$/.test(gateway) && config.SUPABASE_PUBLISHABLE_KEY === 'sb_publishable_fixture_h1',
      'Gateway ou identidade sintética inválida.')
    const etiquetas = JSON.parse(docker(['inspect', '--format', '{{json .Config.Labels}}', api[1]]))
    exigir(docker(['port', api[1], '80/tcp']) === gateway.slice(7) &&
      etiquetas?.['org.magika.lab.execucao'] === api[2],
      'Gateway não corresponde ao container descartável.')
    const membros = docker(['network', 'inspect', '--format', '{{range .Containers}}{{println .Name}}{{end}}',
      'magika-app-h1-' + api[2] + '-rede']).split(/\r?\n/)
    exigir(membros.includes(api[1]) && membros.includes(container), 'Gateway e catálogo pertencem a laboratórios diferentes.')
    const sql = texto => docker(['exec', '-i', container, 'psql', '-U', 'postgres', '-XAtq', '-d', database,
      '-v', 'ON_ERROR_STOP=1', '-f', '-'], texto)
    exigir(sql('select current_database();') === database, 'Banco descartável indisponível.')
    const workerId = config.WORKER_OPERACIONAL_ID
    exigir(/^[0-9a-f-]{36}$/.test(workerId), 'Identidade de criação inválida.')
    cliente = await autenticarWorkerOperacional(config, 'criacao')
    const supabase = clienteRpcWorkerOperacional(cliente, workerId)

    etapa = 'preparação das evidências'
    const turmaId = somentePreflight ? turmaAnterior : randomUUID()
    evidencia.turmaId = turmaId
    pasta = join('C:/Projetos/Magika-CRM/logs', somentePreflight ? 'F04-B-preflight-' + randomUUID() : 'F04-B-' + turmaId)
    await mkdir(pasta)
    Object.assign(process.env, {
      WA_AUTH_DIR: authDir, WA_CONTA_AUTORIZADA: bot,
      WA_BAILEYS_VERSION: '2.3000.1056491763',
      WA_CRIACAO_JOURNAL_DIR: pasta, WA_CRIACAO_JOURNAL_HMAC: randomBytes(32).toString('hex')
    })
    const guardar = () => writeFile(join(pasta, 'resultado.json'), JSON.stringify(evidencia, null, 2))
    await writeFile(join(pasta, 'journal-referencia.key'), process.env.WA_CRIACAO_JOURNAL_HMAC, { mode: 0o600, flag: 'wx' })
    console.log('[INFO] Diretório de evidências da homologação: ' + pasta)

    etapa = 'matrículas sintéticas e elegibilidade'
    if (!sql("select to_regprocedure('public.crm_listar_impedimentos_capacidade_whatsapp(integer)');")) {
      exigir(!somentePreflight, 'Migration incremental ausente.')
      sql(await readFile(new URL('../migrations/20261204090000_lote_tecnico_criacao_grupo.sql', import.meta.url), 'utf8'))
    }
    const curso = randomUUID(), produto = randomUUID()
    const alunos = telefones?.map((telefone, i) => ({ aluno_id: randomUUID(), matricula: randomUUID(), telefone, i: i + 1 }))
    if (!somentePreflight) sql(`begin;
      insert into public.cursos(id,nome,formato) values ('${curso}','Curso sintético F04-B','turma');
      insert into public.turmas(id,curso_id,nome,data_inicio,data_fim,status,inicio_em,fuso_horario)
        values ('${turmaId}','${curso}','Turma ${turmaId.slice(0, 8)}',current_date-1,current_date+29,'ativa',now()-interval '1 day','America/Recife');
      insert into public.produtos(id,curso_id,turma_id,nome,tipo,preco,duracao_dias)
        values ('${produto}','${curso}','${turmaId}','Matrícula F04-B','matricula_turma',10,30);
      ${alunos.map(a => `insert into public.alunos(id,nome,telefone) values ('${a.aluno_id}','Aluno sintético ${a.i}','+${a.telefone}');
      insert into public.matriculas(id,aluno_id,curso_id,turma_id,produto_id,status)
        values ('${a.matricula}','${a.aluno_id}','${curso}','${turmaId}','${produto}','ativa');
      insert into public.pagamentos(aluno_id,produto_id,matricula_id,valor,status,provedor,duracao_dias_contratada,pago_em)
        values ('${a.aluno_id}','${produto}','${a.matricula}',10,'aprovado','manual',30,now());`).join('\n')}
      commit;`)
    const lista = JSON.parse(sql(`select coalesce(jsonb_agg(jsonb_build_object('aluno_id',aluno_id,'jid',jid) order by pago_em,aluno_id,pagamento_id),'[]'::jsonb)
      from integracao_privada.elegiveis_criacao_grupo_multipla('${turmaId}',null);`))
    exigir(lista.length === 3 && (!alunos || alunos.every(a => lista.some(p => p.aluno_id === a.aluno_id && p.jid === a.telefone + '@s.whatsapp.net'))),
      'A turma não tem exatamente os três alunos elegíveis.')
    evidencia.elegiveis = 3
    console.log('[OK] Elegibilidade confirmada para 3 matrículas.')

    etapa = 'abertura da sessão autorizada'
    wa = createWhatsApp({ pasta: authDir, contaAutorizada: bot })
    wa.start()
    await wa.waitOpen(120000)
    const adapter = createBaileysGroupCreationAdapter(wa)
    etapa = 'disponibilidade do adaptador'
    await adapter.validarDisponibilidade()
    etapa = 'consulta ao grupo F04 anterior'
    const grupoAnterior = await adapter.consultarGrupo(anterior)
    const resolvidos = []
    for (const [indice, participante] of lista.entries()) {
      etapa = `resolução PN/LID do participante ${indice + 1}`
      const [resolvido] = await adapter.resolverParticipantesIniciais([participante])
      resolvidos.push(resolvido)
    }
    etapa = 'unicidade PN/LID'
    const conta = wa.socket().user
    exigir(resolvidos.every(p => p.lid) && new Set(resolvidos.map(p => p.lid)).size === 3 &&
      resolvidos.every(p => p.lid !== conta?.lid && p.jid !== adapter.contaCriacao()),
      'PN/LID não comprovados ou conflito com a conta administradora.')
    evidencia.preflightPnLid = 3
    if (somentePreflight) {
      evidencia.resultado = 'preflight aprovado'
      await guardar()
      console.log('[OK] Validação prévia concluída. Sessão autorizada, grupo anterior disponível, 3 participantes confirmados por PN/LID e 0 chamadas de criação.')
      console.log('[BLOQUEADO] Liberação para produção: NO-GO.')
      return
    }

    etapa = 'criação única e confirmação individual'
    const repositorio = createSupabaseGroupCreationRepository({ supabase, workerId })
    const correlacao = criarCorrelacaoOperacional({ supabase, workerId, ambiente: 'PRODUCAO', adapter })
    const resolver = adapter.resolverParticipantesIniciais
    adapter.resolverParticipantesIniciais = async reservados => {
      const atuais = await resolver(reservados)
      exigir(atuais.length === 3 && atuais.every(atual => resolvidos.some(p =>
        p.aluno_id === atual.aluno_id && p.jid === atual.jid && p.lid === atual.lid && p.pnConfirmado === atual.pnConfirmado)),
      'Identidade ou elegibilidade mudou depois do preflight.')
      return atuais
    }
    const criarGrupo = adapter.criarGrupo
    adapter.criarGrupo = async (nome, jids, opcoes) => {
      exigir(evidencia.groupCreate === 0 && jids.length === 3 && new Set(jids).size === 3 &&
        jids.every(jid => lista.some(p => p.jid === jid)), 'Payload F04-B inválido.')
      evidencia.groupCreate = 1
      await guardar()
      return criarGrupo(nome, jids.map(jid => resolvidos.find(p => p.jid === jid)?.pnConfirmado ?? jid), opcoes)
    }
    const opcoes = { turmaId, maxParticipantes: 3, adapter, correlacao, repositorio }
    const criado = await executarCriacaoGrupo(opcoes)
    if (/^\d+(?:-\d+)?@g\.us$/.test(criado.grupoJid ?? '')) evidencia.grupoJid = criado.grupoJid
    evidencia.statusCriacao = criado.status
    exigir(criado.status === 'confirmado' && evidencia.groupCreate === 1 && evidencia.grupoJid &&
      evidencia.grupoJid !== anterior, 'Criação não confirmada. Consulte o journal para reconciliação.')
    const meta = await adapter.consultarGrupo(evidencia.grupoJid)
    const presencas = classificarParticipantesIniciais(meta, resolvidos)
    evidencia.presencas = alunos.map(a => ({ aluno: a.i, status: presencas.find(p => p.aluno_id === a.aluno_id)?.status }))
    evidencia.totalMembros = meta.participants.length
    exigir(evidencia.totalMembros === 4 && adapter.identificarAdministrador(meta) &&
      evidencia.presencas.every(p => p.status === 'presente'), 'Presença dos quatro membros não comprovada.')
    evidencia.grupoAnteriorPreservado = (await adapter.consultarGrupo(anterior)).subject === grupoAnterior.subject
    exigir(evidencia.grupoAnteriorPreservado, 'Grupo anterior não confirmado.')
    const repeticao = await executarCriacaoGrupo(opcoes)
    exigir(repeticao.status === 'grupo_existente' && repeticao.grupoJid === evidencia.grupoJid &&
      evidencia.groupCreate === 1, 'Repetição não retornou o mesmo grupo.')

    etapa = 'persistência e ausência de duplicidade'
    evidencia.banco = JSON.parse(sql(`select jsonb_build_object(
      'criacao',count(distinct o.id),'chamadas',max(o.tentativas_externas),'concluidas',count(distinct o.id) filter (where o.status='concluida'),
      'vinculos',count(distinct t.grupo_whatsapp_id),'presencas',count(distinct p.aluno_id) filter (where p.status='presente'),
      'acessos',count(distinct a.aluno_id))
      from public.operacoes_criacao_grupo_whatsapp o
      join public.turmas_grupos_whatsapp t on t.turma_id=o.turma_id and t.ativo
      join public.grupos_whatsapp g on g.id=t.grupo_whatsapp_id and g.whatsapp_group_id='${evidencia.grupoJid}'
      left join public.participantes_criacao_grupo_whatsapp p on p.operacao_criacao_id=o.id
      left join public.periodos_acesso a on a.grupo_id=g.id
      where o.turma_id='${turmaId}';`))
    const b = evidencia.banco
    exigir(b.criacao === 1 && b.chamadas === 1 && b.concluidas === 1 && b.vinculos === 1 &&
      b.presencas === 3 && b.acessos === 3, 'Persistência ou unicidade não comprovada.')
    evidencia.resultado = 'aprovado'
    await guardar()
    console.log('[SUCESSO] F04-B aprovado. 1 grupo criado, 4 membros confirmados, incluindo a conta administradora, e 3 concessões de acesso registradas.')
    console.log('[BLOQUEADO] Liberação para produção: NO-GO.')
  } catch (erro) {
    const mensagensSeguras = /^(?:Novo pareamento bloqueado|Credenciais da conta autorizada indisponiveis|Conta conectada diverge da conta autorizada|Falha ao inicializar sessao WhatsApp|Sessao encerrada pelo WhatsApp|Consulta de identidade sem uma conta WhatsApp inequívoca|PN inicial diverge do cadastro fora da equivalência brasileira|Equivalência brasileira sem confirmação pelo mesmo LID|LID inicial invalido|PN\/LID não comprovados ou conflito com a conta administradora)\.$/
    const detalhe = etapa === 'validação do laboratório' || mensagensSeguras.test(erro.message) ? ` ${erro.message}` : ''
    if (pasta) await writeFile(join(pasta, 'resultado.json'), JSON.stringify({
      ...evidencia, etapa, diagnostico: detalhe.trim() || 'consulte a etapa indicada', resultado: 'interrompido'
    }, null, 2)).catch(() => {})
    throw new Error(`F04-B interrompido na etapa de ${etapa}.${detalhe} Preserve o journal e consulte o estado antes de repetir.`, { cause: erro })
  } finally {
    await Promise.allSettled([wa?.stop(), cliente && encerrarClienteWorkerOperacional(cliente)])
  }
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) executar().catch(erro => {
  console.error(erro.message.startsWith('[BLOQUEADO]') ? erro.message : `[ERRO] ${erro.message}`)
  console.error('[BLOQUEADO] Liberação para produção: NO-GO.')
  process.exitCode = 1
})
