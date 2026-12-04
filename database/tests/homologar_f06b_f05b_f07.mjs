import { createHash, randomBytes, randomUUID } from 'node:crypto'
import { spawn, spawnSync } from 'node:child_process'
import { mkdir, readFile, writeFile } from 'node:fs/promises'
import { createInterface } from 'node:readline/promises'
import { join } from 'node:path'
import { fileURLToPath } from 'node:url'
import { localizarSessaoF04 } from './homologar_f04b.mjs'
import { createWhatsApp } from '../../src/whatsapp.js'
import { createBaileysGroupAdapter, normalizarTelefone } from '../../src/baileysGrupos.js'
import { createBaileysGroupCreationAdapter } from '../../src/baileysCriacaoGrupo.js'
import { autenticarWorkerOperacional, encerrarClienteWorkerOperacional } from '../../src/autenticacaoWorkerOperacional.js'

const turma = '40ed548b-9889-476a-8e60-6ea761b7317a'
const base = 'C:/Projetos/Magika-CRM/logs'
const somentePreflight = process.argv[2] === '--preflight'
const reconciliarF05 = process.argv[2] === '--reconciliar-f05'
const retomarF05 = reconciliarF05 || process.argv[2] === '--retomar-f05'
let etapa = 'carregamento do laboratório'
let pasta
const resultado = { turma, estado: 'NO-GO' }
const exigir = (ok, mensagem) => { if (!ok) throw new Error(mensagem) }
const uuid = v => /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/.test(v)
const json = async f => JSON.parse(await readFile(f, 'utf8'))
function docker(args, input) {
  const r = spawnSync('docker', args, { encoding: 'utf8', input, timeout: 20000 })
  exigir(r.status === 0, 'Docker ou SQL rejeitou a operação local.')
  return r.stdout.trim()
}

async function executar() {
  console.log(`[INFO] Magika CRM | Laboratório descartável | Grupos e notificações WhatsApp | ${retomarF05 ? 'F05-B e F07 — retomada' : 'F06-B, F05-B e F07 — homologação'}`)
  const { controle, authDir, bot } = await localizarSessaoF04()
  const lab = await json(join(controle, 'pronto.json'))
  const fixture = await json(lab.arquivo)
  const api = /^http:\/\/(magika-app-h1-([0-9a-f]{10})-api)$/.exec(fixture.url)
  exigir(api && /^magika-catalogo-[0-9a-f]{10}$/.test(lab.container) &&
    /^magika_concorrencia_[0-9a-f]{10}$/.test(lab.database) && /^http:\/\/127\.0\.0\.1:\d+$/.test(lab.gateway) &&
    docker(['port', api[1], '80/tcp']) === lab.gateway.slice(7) &&
    docker(['network','inspect','--format','{{range .Containers}}{{println .Name}}{{end}}',
      `magika-app-h1-${api[2]}-rede`]).split(/\r?\n/).includes(lab.container), 'Laboratório descartável não localizado.')
  const sql = texto => docker(['exec','-i',lab.container,'psql','-U','postgres','-d',lab.database,
    '-XAtq','-v','ON_ERROR_STOP=1','-f','-'], texto)
  for (const papel of retomarF05 ? ['inclusao','notificacao'] : ['remocao','inclusao','notificacao']) {
    etapa = 'vínculo de ' + papel
    const cfg = fixture.workersLab?.[papel]
    exigir(cfg?.SUPABASE_URL === lab.gateway && cfg.SUPABASE_PUBLISHABLE_KEY === 'sb_publishable_fixture_h1',
      'Identidade fora do gateway descartável.')
    const cliente = await autenticarWorkerOperacional(cfg, papel)
    await encerrarClienteWorkerOperacional(cliente)
  }
  etapa = 'grupo e concessões F04-B'
  const f04 = await json(join(base, 'F04-B-' + turma, 'resultado.json'))
  const jid = f04.grupoJid
  exigir(f04.resultado === 'aprovado' && f04.groupCreate === 1 && /^\d+@g\.us$/.test(jid), 'Evidência de criação inválida.')
  const alunos = JSON.parse(sql(`select coalesce(jsonb_agg(row_to_json(x) order by x.ordem),'[]'::jsonb) from (
    select a.id aluno, a.telefone, p.ordem, p.matricula_id matricula, pg.grupo_id grupo, pg.status,
      mp.produto_id produto, count(pa.id) filter (where pa.status='ativo' and pa.inicio_em<now() and pa.termina_em>now()) vigentes
    from public.operacoes_criacao_grupo_whatsapp oc
    join public.participantes_criacao_grupo_whatsapp p on p.operacao_criacao_id=oc.id
    join public.alunos a on a.id=p.aluno_id
    join public.matriculas mp on mp.id=p.matricula_id and mp.status='ativa'
    join public.turmas_grupos_whatsapp tg on tg.turma_id=oc.turma_id and tg.ativo
    join public.grupos_whatsapp g on g.id=tg.grupo_whatsapp_id and g.whatsapp_group_id='${jid}' and g.ativo and g.autorizado
    join public.participacoes_grupo pg on pg.grupo_id=g.id and pg.aluno_id=a.id
    left join public.periodos_acesso pa on pa.grupo_id=g.id and pa.aluno_id=a.id
    where oc.turma_id='${turma}' and oc.status='concluida' and p.status='presente' and oc.execucao_integracao_id is null
    group by a.id,p.ordem,p.matricula_id,pg.grupo_id,pg.status,mp.produto_id) x;`))
  exigir(alunos.length === 3 && alunos.every((a,i) => a.ordem === i+1 &&
    [a.aluno,a.grupo,a.matricula,a.produto].every(uuid)), 'As três participações e concessões vigentes não conferem.')
  const [inicial, ...alvos] = alunos
  const ids = alvos.map(a => `'${a.aluno}'`).join(',')
  const grupo = inicial.grupo
  exigir(alunos.every(a => a.grupo === grupo), 'Participações de grupos distintos.')
  exigir(inicial.status === 'membro' && inicial.vigentes === 1, 'Acesso do aluno inicial não está preservado.')
  const pendencia = alvos.every(a => a.status === 'remocao_pendente' && a.vigentes === 0)
  exigir(retomarF05 ? alvos.every(a => a.status === 'removido' && a.vigentes === 0) :
    pendencia || alvos.every(a => a.status === 'membro' && a.vigentes === 1), 'Estado dos dois alvos diverge da etapa solicitada.')
  const anteriores = pendencia ? JSON.parse(sql(`select coalesce(jsonb_agg(jsonb_build_object('id',o.id,'aluno',o.aluno_id,
    'reivindicavel',o.status='falha' and o.worker_id is null and o.lease_token is null and o.lease_expires_at is null
      and o.mutacao_autorizada_em is null and o.mutacao_inicio_em is null and o.agendada_para<=now(),
    'vencido',exists(select 1 from public.periodos_acesso p where p.grupo_id=o.grupo_id and p.aluno_id=o.aluno_id
      and p.status='vencido' and p.termina_em<=now())) order by o.aluno_id),'[]'::jsonb)
    from public.operacoes_grupo_whatsapp o where o.grupo_id='${grupo}' and o.aluno_id in (${ids})
      and o.acao='remover' and o.status in ('pendente','processando','falha','indeterminada');`)) : []
  exigir(!pendencia || (anteriores.length === 2 && new Set(anteriores.map(o => o.aluno)).size === 2 &&
    anteriores.every(o => uuid(o.id) && o.reivindicavel && o.vencido)),
    'Remoções anteriores com lease, marcador, reagendamento ou resultado incerto. Reconciliação obrigatória.')
  const candidatos = JSON.parse(sql(`select coalesce(jsonb_agg(jsonb_build_object('id',id,'telefone',telefone)),'[]'::jsonb)
    from public.alunos where execucao_integracao_id is null and regexp_replace(telefone,'[^0-9]','','g') like '%6755';`))
  let destinatario = candidatos.length === 1 && candidatos[0]
  exigir(!destinatario || (uuid(destinatario.id) && normalizarTelefone(destinatario.telefone)?.endsWith('6755')),
    'O cadastro do destinatário consentido para F07 é inválido.')
  Object.assign(process.env, { WA_BAILEYS_VERSION:'2.3000.1056491763' })
  const inclusoesAnteriores = retomarF05 ? JSON.parse(sql(`select coalesce(jsonb_agg(to_jsonb(x) order by x.aluno_id),'[]'::jsonb) from (
    select o.id,o.aluno_id,o.pagamento_id,o.status
    from public.operacoes_grupo_whatsapp o join public.pagamentos pg on pg.id=o.pagamento_id and pg.status='aprovado'
    where o.grupo_id='${grupo}' and o.aluno_id in (${ids}) and o.acao='adicionar'
    and o.status in ('indeterminada','falha') and o.worker_id is null and o.lease_token is null
    and o.mutacao_inicio_em is not null and o.tentativas=1
    and o.resultado#>>'{finalizacoes,0,resultado,diagnostico_erro,codigo_whatsapp}'='400'
    and (o.status='indeterminada' or o.mutacao_reconciliada_em is not null)
    and not exists(select 1 from public.periodos_acesso p where p.pagamento_id=o.pagamento_id and p.grupo_id=o.grupo_id)
    and exists(select 1 from public.primeira_concessao_operacional(o))
  ) x;`)) : []
  exigir(!retomarF05 || (inclusoesAnteriores.length === 2 && new Set(inclusoesAnteriores.map(o => o.aluno_id)).size === 2 &&
    inclusoesAnteriores.every(o => uuid(o.id) && uuid(o.pagamento_id))), 'Inclusões existentes incompatíveis com retomada segura.')
  const presencasIniciais = retomarF05 ? [1] : [1,2,3]
  let destinoConfirmado
  const observar = async (presentes, alvoPrivado = false) => {
    const wa = createWhatsApp({ contaAutorizada:bot, pasta:authDir })
    try {
      wa.start()
      await wa.waitOpen(120000)
      const leitura = createBaileysGroupCreationAdapter(wa)
      const meta = await leitura.consultarGrupo(jid)
      exigir(meta.subject === 'Curso sintético F04-B - Turma 40ed548b [MG-69FEJ1421TTBXR10]' &&
        meta.participants.length === presentes.length + 1 && leitura.identificarAdministrador(meta),
        'Grupo, contagem ou bot administrador divergente.')
      const adaptador = createBaileysGroupAdapter(wa)
      for (const a of alunos) {
        const observado = await adaptador.consultarGrupo(jid, a.telefone)
        exigir(presentes.includes(a.ordem)
          ? observado.statusIdentificacao === 'inequivoca' && observado.alvoAindaPresente
          : observado.statusIdentificacao === 'ausente' && observado.listaComparavelNoModo,
        `Presença ou ausência PN/LID inconclusiva para o aluno ${a.ordem}.`)
        if (pendencia && presentes.length === 3 && a.ordem > 1) {
          const operacao = anteriores.find(o => o.aluno === a.aluno)
          const cadastrado = normalizarTelefone(a.telefone) + '@s.whatsapp.net'
          const observadoPn = observado.participanteJid
          exigir(/^\d+@s\.whatsapp\.net$/.test(observadoPn) && /^\d+@s\.whatsapp\.net$/.test(cadastrado),
            'PN cadastrado ou observado inválido.')
          const prova = sql(`select public.mutacao_whatsapp_elegivel(o,'${cadastrado}'),
            public.mutacao_whatsapp_elegivel(o,'${observadoPn}') from public.operacoes_grupo_whatsapp o where id='${operacao.id}';`)
          exigir(prova.startsWith('t|'), `Banco não autorizaria o PN cadastrado do aluno ${a.ordem}.`)
          console.log(`[OK] Participante ${a.ordem} presente e identificado por PN/LID. O PN cadastrado é elegível para autorização. ${prova === 't|f' ? 'O PN de transporte diverge do cadastro.' : 'O PN de transporte também é elegível.'}`)
        }
      }
      if (alvoPrivado) {
        const pn = normalizarTelefone(destinatario.telefone) + '@s.whatsapp.net'
        const [prova] = await leitura.resolverParticipantesIniciais([{ aluno_id:destinatario.id, jid:pn }])
        exigir(prova?.lid, 'A identidade PN/LID do destinatário de F07 não foi confirmada.')
        destinoConfirmado = prova.pnConfirmado ?? prova.jid
      }
    } finally {
      await wa.stop()
    }
  }
  etapa = 'preflight WhatsApp e PN/LID'
  await observar(presencasIniciais, Boolean(destinatario))
  if (retomarF05) {
    etapa = 'reconciliação das inclusões F05-B'
    const consultado = new Date().toISOString()
    const pendentes = inclusoesAnteriores.filter(o => o.status === 'indeterminada')
    if (pendentes.length) sql(`begin;
      ${pendentes.map(o => {
        const cadastro = alunos.find(a => a.aluno === o.aluno_id)
        const pn = normalizarTelefone(cadastro.telefone) + '@s.whatsapp.net'
        const prova = { operacao_id:o.id, aluno_id:o.aluno_id, grupo_jid:jid, consultado_em:consultado,
          consulta_conclusiva:true,membro_encontrado:false,presenca:'ausente',
          motivo:'sem_correspondencia_na_lista_comparavel',pn_sha256:createHash('sha256').update(pn).digest('hex') }
        return `do $$ declare atualizado integer; begin
          update public.operacoes_grupo_whatsapp set mutacao_retorno_em=
            (resultado#>>'{finalizacoes,0,registrada_em}')::timestamptz
            where id='${o.id}' and grupo_id='${grupo}' and aluno_id='${o.aluno_id}' and pagamento_id='${o.pagamento_id}'
              and status='indeterminada' and worker_id is null and lease_token is null
              and mutacao_retorno_em is null and mutacao_inicio_em is not null
              and (resultado#>>'{finalizacoes,0,registrada_em}')::timestamptz>=mutacao_inicio_em
              and resultado#>>'{finalizacoes,0,resultado,diagnostico_erro,codigo_whatsapp}'='400'
              and resultado#>>'{finalizacoes,0,resultado,diagnostico_erro,categoria}'='bad_request'
              and resultado#>>'{finalizacoes,0,resultado,diagnostico_erro,etapa}'='groupParticipantsUpdate';
          get diagnostics atualizado = row_count;
          if atualizado<>1 then raise exception 'Retorno 400 não comprovado'; end if;
          if public.reconciliar_inclusao_grupo_whatsapp('${o.id}',false,'${JSON.stringify(prova)}'::jsonb,
            'F05-B: retorno HTTP 400 persistido e ausência PN/LID confirmada no mesmo grupo') is distinct from 'falha'
          then raise exception 'Reconciliação não confirmou ausência'; end if;
        end $$;`
      }).join('\n')}
      commit;`)
    console.log('[OK] F05-B reconciliado. 2 participantes ausentes, com operações de inclusão e pagamentos originais preservados.')
  } else console.log('[OK] Validação prévia concluída. Grupo existente, conta administradora, 3 participantes e 3 vínculos de worker confirmados.')
  if (!destinatario) console.log('[ATENÇÃO] F07 depende da identificação do destinatário consentido. O número completo será solicitado.')
  if (somentePreflight || reconciliarF05) {
    console.log('[BLOQUEADO] Liberação para produção: NO-GO.')
    return
  }
  exigir(process.stdin.isTTY, 'Execute no PowerShell interativo.')
  pasta = join(base,'F06-B-F05-B-F07-' + randomUUID())
  await mkdir(pasta)
  console.log('[INFO] Diretório de evidências da homologação: ' + pasta)
  const rl = createInterface({input:process.stdin,output:process.stdout})
  const confirmar = async (rotulo, texto) => exigir((await rl.question(`[ATENÇÃO] ${texto} Digite ${rotulo}: `)).trim() === rotulo,
    `[BLOQUEADO] ${rotulo} sem autorização confirmada. A execução foi interrompida.`)
  const guardar = () => writeFile(join(pasta,'resultado.json'), JSON.stringify(resultado,null,2))
  const worker = async (papel, arquivo, vars) => {
    const ambiente = Object.fromEntries(Object.entries(process.env).filter(([k]) => !/^(SUPABASE_|WORKER_|WA_|ENVIO_|MAGIKA_)/i.test(k)))
    const filho = spawn(process.execPath,[arquivo],{cwd:fileURLToPath(new URL('../../',import.meta.url)),env:{...ambiente,...fixture.workersLab[papel],
      WA_AUTH_DIR:authDir,WA_CONTA_AUTORIZADA:bot, WA_BAILEYS_VERSION:'2.3000.1056491763',
      WORKER_CONFIRMA_PRODUCAO:'SIM',WA_DEDICADO_CONFIRMADO:'SIM',...vars},stdio:['ignore','pipe','pipe']})
    let log = ''
    for (const canal of [filho.stdout,filho.stderr]) canal.on('data',b => { log += b })
    const code = await new Promise((resolve,reject) => { filho.once('error',reject); filho.once('close',resolve) })
    // Guardar apenas códigos e categorias, sem JIDs, números ou dados de autenticação.
    const diagnosticos = [...log.matchAll(/"(?:categoria|etapa)"\s*:\s*"([a-z0-9_]+)"/gi)].map(m => m[1])
    await writeFile(join(pasta,papel+'.json'),JSON.stringify({code,diagnosticos}))
    exigir(code === 0, `Worker de ${papel} retornou código ${code}.`)
  }
  const operacoes = (acao, filtro) => JSON.parse(sql(`select coalesce(jsonb_agg(id order by aluno_id),'[]'::jsonb)
    from public.operacoes_grupo_whatsapp where grupo_id='${grupo}' and aluno_id in (${ids}) and acao='${acao}' and ${filtro};`))
  const verificarOperacoes = (ops,status) => {
    exigir(ops.length === 2 && ops.every(uuid), 'Não há exatamente duas operações válidas.')
    exigir(sql(`select count(*) from public.operacoes_grupo_whatsapp where id in ('${ops.join("','")}') and status='concluida';
      select count(*) from public.participacoes_grupo where grupo_id='${grupo}' and aluno_id in (${ids}) and status='${status}';`).split(/\r?\n/).join('|') === '2|2',
      'Conclusão individual ou estado das participações não comprovados no banco.')
  }
  try {
    if (!destinatario) {
      etapa = 'identificação privada do destinatário F07'
      const telefone = normalizarTelefone(await rl.question('[INFO] Informe o número WhatsApp do destinatário consentido para F07, com código do país e DDD: '))
      exigir(telefone?.endsWith('6755'), 'Número inválido ou divergente do sufixo autorizado.')
      const encontrado = candidatos.find(a => normalizarTelefone(a.telefone) === telefone)
      destinatario = encontrado || { id:randomUUID(), telefone, novo:true }
      await observar(presencasIniciais, true)
    }
    if (!retomarF05) {
    etapa = 'F06-B vencimento e remoção'
    await confirmar('F06-B', pendencia ? 'Autoriza retomar as 2 remoções reconciliadas em um único lote?' :
      'Autoriza simular o vencimento de 2 concessões de acesso e remover em lote somente os participantes 2 e 3?')
    const removidos = pendencia ? anteriores.map(o => o.id) : JSON.parse(sql(`begin;
      do $$ begin
        if exists(select 1 from public.periodos_acesso where execucao_integracao_id is null and status='ativo' and termina_em<=now()) or
          exists(select 1 from public.participacoes_grupo where execucao_integracao_id is null and status='remocao_pendente') then
          raise exception 'Fila de vencimento não isolada';
        end if;
        update public.periodos_acesso set termina_em=now()-interval '1 second'
        where grupo_id='${grupo}' and aluno_id in (${ids}) and status='ativo' and inicio_em<now()-interval '1 second' and termina_em>now();
        if not found then raise exception 'Sem acessos válidos para vencer'; end if;
        perform public.processar_acessos_vencidos();
        if (select count(*) from public.operacoes_grupo_whatsapp where grupo_id='${grupo}' and aluno_id in (${ids}) and acao='remover' and status='pendente')<>2 then
          raise exception 'O vencimento não gerou exatamente duas remoções';
        end if;
      end $$;
      select jsonb_agg(id order by aluno_id) from public.operacoes_grupo_whatsapp
       where grupo_id='${grupo}' and aluno_id in (${ids}) and acao='remover' and status='pendente';
      commit;`))
    exigir(removidos.length === 2 && removidos.every(uuid), 'Fila de remoção divergente.')
    await worker('remocao','src/workerGrupos.js',{WORKER_GRUPOS_MODE:'PRODUCAO',WORKER_GRUPOS_OPERACAO_ID:removidos.join(','),
      WORKER_GRUPOS_CONFIRMA_REMOCAO:'SIM',MAGIKA_LOTE_ESTRITO:'SIM'})
    verificarOperacoes(removidos,'removido')
    await observar([1])
    resultado.f06b = { operacoes:removidos, confirmadas:2, membros:2 }
    await guardar()
    console.log('[SUCESSO] F06-B confirmado no WhatsApp e no banco local. 2 remoções concluídas. O participante inicial e a conta administradora permanecem no grupo.')
    }

    etapa = 'F05-B concessões e inclusão'
    await confirmar('F05-B', retomarF05 ? 'Autoriza retomar em lote as 2 inclusões vinculadas aos pagamentos existentes?' :
      'Autoriza registrar 2 novas concessões de acesso sintéticas e incluir novamente os participantes em um único lote?')
    const pagamentos = retomarF05 ? inclusoesAnteriores.map(o => o.pagamento_id) : alvos.map(() => randomUUID())
    if (!retomarF05) sql(`begin; insert into public.pagamentos(id,aluno_id,produto_id,matricula_id,valor,status,provedor,duracao_dias_contratada,pago_em)
      values ${alvos.map((a,i) => `('${pagamentos[i]}','${a.aluno}','${a.produto}','${a.matricula}',10,'aprovado','manual',30,now())`).join(',')};
      do $$ begin if (select count(*) from public.operacoes_grupo_whatsapp o
        where o.grupo_id='${grupo}' and o.pagamento_id in ('${pagamentos.join("','")}') and o.status='pendente'
          and o.acao='adicionar' and exists(select 1 from public.primeira_concessao_operacional(o)))<>2
        then raise exception 'Concessões não elegíveis'; end if; end $$; commit;`)
    if (retomarF05) {
      const espera = Number(sql(`select greatest(0,ceil(extract(epoch from max(agendada_para)-now()))) from public.operacoes_grupo_whatsapp
        where id in ('${inclusoesAnteriores.map(o => o.id).join("','")}') and status='falha';`))
      if (espera > 0) {
        console.log(`[INFO] F05-B aguarda ${espera} segundos do intervalo de segurança após a reconciliação.`)
        await new Promise(resolve => setTimeout(resolve, (espera + 1) * 1000))
      }
    }
    const inclusoes = operacoes('adicionar',`status='${retomarF05 ? 'falha' : 'pendente'}' and pagamento_id in ('${pagamentos.join("','")}')`)
    exigir(inclusoes.length === 2 && inclusoes.every(uuid), 'Fila de inclusão divergente.')
    await worker('inclusao','src/workerInclusaoGrupos.js',{WORKER_INCLUSAO_MODE:'PRODUCAO',WORKER_INCLUSAO_OPERACAO_ID:inclusoes.join(','),
      WORKER_INCLUSAO_CONFIRMA_ADICAO:'SIM',MAGIKA_LOTE_ESTRITO:'SIM'})
    verificarOperacoes(inclusoes,'membro')
    exigir(sql(`select count(*) from public.periodos_acesso where grupo_id='${grupo}' and pagamento_id in ('${pagamentos.join("','")}') and status='ativo' and termina_em>now();`) === '2',
      'Os dois novos períodos vigentes não foram comprovados.')
    await observar([1,2,3])
    resultado.f05b = { operacoes:inclusoes, confirmadas:2, membros:4 }
    await guardar()
    console.log('[SUCESSO] F05-B confirmado no WhatsApp e no banco local. 2 inclusões concluídas, 2 concessões vigentes e 4 membros no mesmo grupo.')

    etapa = 'F07 notificação privada'
    await confirmar('F07','Autoriza o envio de 1 notificação privada de homologação ao destinatário consentido?')
    const id = randomUUID()
    const journal = join(pasta,'journal-f07')
    await mkdir(journal)
    await writeFile(join(pasta,'journal-f07.key'), randomBytes(32).toString('hex'), {mode:0o600,flag:'wx'})
    sql(`begin;
      do $$ begin if exists(select 1 from public.notificacoes where execucao_integracao_id is null
          and status in ('pendente','falha','processando') and agendada_para<=now())
        then raise exception 'Fila privada não está isolada'; end if; end $$;
      ${destinatario.novo ? `insert into public.alunos(id,nome,telefone) values('${destinatario.id}','Destinatário sintético F07','+${destinatario.telefone}');` : ''}
      insert into public.notificacoes(id,aluno_id,tipo,canal,status,chave_evento,mensagem)
       values('${id}','${destinatario.id}','mensagem_manual','whatsapp','pendente','${id}','Magika CRM — confirmação do ensaio privado F07.');
      commit;`)
    await worker('notificacao','src/worker.js',{WORKER_MODE:'PRODUCAO',WORKER_LIMIT:'1',MAGIKA_NOTIFICACAO_ALVO:id,
      MAGIKA_NOTIFICACAO_PN:destinoConfirmado,
      WA_NOTIFICACAO_JOURNAL_DIR:journal,WA_NOTIFICACAO_JOURNAL_HMAC:await readFile(join(pasta,'journal-f07.key'),'utf8')})
    exigir(sql(`select count(*) from public.notificacoes where id='${id}' and status='enviada' and id_externo is not null;`) === '1',
      'Aceite do WhatsApp e confirmação no banco não comprovados. Consulte o journal antes de repetir.')
    resultado.f07 = { notificacao:id, destino:'6755', estado:'enviada' }
    await guardar()
    console.log('[SUCESSO] F07 concluído. 1 notificação privada aceita pelo WhatsApp e registrada como enviada no banco local.')
    console.log('[BLOQUEADO] Liberação para produção: NO-GO.')
  } finally {
    rl.close()
  }
}

executar().catch(async erro => {
  if (pasta) await writeFile(join(pasta,'resultado.json'),JSON.stringify({...resultado,etapa,resultado:'interrompido'},null,2)).catch(() => {})
  console.error(erro.message.startsWith('[BLOQUEADO]') ? erro.message : `[ERRO] ${etapa}. ${erro.message}`)
  console.error('[BLOQUEADO] Liberação para produção: NO-GO.')
  process.exitCode=1
})
