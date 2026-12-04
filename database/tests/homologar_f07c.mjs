import { randomBytes, randomUUID } from 'node:crypto'
import { spawn, spawnSync } from 'node:child_process'
import { mkdir, readFile, writeFile } from 'node:fs/promises'
import { join } from 'node:path'
import { createInterface } from 'node:readline/promises'
import { fileURLToPath } from 'node:url'
import { createClient } from '@supabase/supabase-js'
import { localizarSessaoF04 } from './homologar_f04b.mjs'
import { createWhatsApp } from '../../src/whatsapp.js'
import { createBaileysGroupCreationAdapter } from '../../src/baileysCriacaoGrupo.js'
import { autenticarWorkerOperacional, encerrarClienteWorkerOperacional } from '../../src/autenticacaoWorkerOperacional.js'

const turma = '40ed548b-9889-476a-8e60-6ea761b7317a'
const nomeGrupo = 'Curso sintético F04-B - Turma 40ed548b [MG-69FEJ1421TTBXR10]'
const modelo = 'homologacao_f07c'
const somentePreflight = process.argv[2] === '--preflight'
const logs = 'C:/Projetos/Magika-CRM/logs'
const json = async path => JSON.parse(await readFile(path, 'utf8'))
let etapa = 'validação do laboratório'
let admin

function exigir(ok, mensagem) {
  if (!ok) throw new Error(mensagem)
}

function docker(args, input) {
  const r = spawnSync('docker', args, { input, encoding: 'utf8', timeout: 20000 })
  exigir(r.status === 0, 'A operação no catálogo Docker descartável falhou.')
  return r.stdout.trim()
}

async function executar() {
  console.log('[INFO] Magika CRM | Laboratório descartável | Notificações WhatsApp | F07-C — comunicado de turma')
  const { controle, authDir, bot } = await localizarSessaoF04()
  const lab = await json(join(controle, 'pronto.json'))
  const fixture = await json(lab.arquivo)
  const api = /^http:\/\/(magika-app-h1-([0-9a-f]{10})-api)$/.exec(fixture.url)
  const cfg = fixture.workersLab?.notificacao
  exigir(api && /^magika-catalogo-[0-9a-f]{10}$/.test(lab.container) &&
    /^magika_concorrencia_[0-9a-f]{10}$/.test(lab.database) && /^http:\/\/127\.0\.0\.1:\d+$/.test(lab.gateway) &&
    cfg?.SUPABASE_URL === lab.gateway && cfg.SUPABASE_PUBLISHABLE_KEY === 'sb_publishable_fixture_h1' &&
    docker(['port', api[1], '80/tcp']) === lab.gateway.slice(7) &&
    docker(['network','inspect','--format','{{range .Containers}}{{println .Name}}{{end}}',
      `magika-app-h1-${api[2]}-rede`]).split(/\r?\n/).includes(lab.container), 'Gateway e catálogo descartáveis não conferem.')
  const sql = texto => docker(['exec','-i',lab.container,'psql','-U','postgres','-d',lab.database,
    '-XAtq','-v','ON_ERROR_STOP=1','-f','-'], texto)
  const anterior = await json(join(logs, 'F04-B-' + turma, 'resultado.json'))
  exigir(anterior.resultado === 'aprovado' && anterior.groupCreate === 1 &&
    anterior.turmaId === turma && /^\d+(?:-\d+)?@g\.us$/.test(anterior.grupoJid), 'Evidência F04-B inválida.')
  const jid = sql(`select jid from magika_private.destino_comunicado_turma('${turma}',null);`)
  exigir(jid === anterior.grupoJid, 'O vínculo coletivo no banco diverge da evidência F04-B.')
  const mensagem = sql(`select mensagem from magika_private.modelos_comunicado_turma where codigo='${modelo}';`)
  exigir(mensagem.startsWith('Magika CRM — Comunicado de homologação'), 'Modelo F07-C indisponível.')
  const chave = 'comunicado_turma:fe4eb434-af66-4b2f-a305-2655d55fcc04'
  const existente = sql(`select status from public.notificacoes where chave_evento='${chave}';`)
  exigir(somentePreflight || !existente,
    'Já há execução ou resultado F07-C. Consulte o journal antes de nova autorização.')

  etapa = 'identidades operacionais'
  const worker = await autenticarWorkerOperacional(cfg,'notificacao')
  try {
    etapa = 'disponibilidade REST da RPC de aceite'
    const nulo = '00000000-0000-0000-0000-000000000000'
    const prova = await worker.rpc('registrar_aceite_comunicado', {
      p_notificacao_id: nulo,
      p_worker_id: nulo,
      p_lease_token: nulo,
      p_referencia: 'PREFLIGHT'
    })
    exigir(
      (!prova.error && prova.data === false) ||
      prova.error?.code === '42501',
      'RPC de aceite indisponivel ou resposta inesperada.'
    )
    console.log('[OK] Endpoint REST de aceite localizado.')
  } finally {
    await encerrarClienteWorkerOperacional(worker)
  }
  admin = createClient(lab.gateway,cfg.SUPABASE_PUBLISHABLE_KEY,{auth:{persistSession:false,autoRefreshToken:false}})
  const sessao = await admin.auth.signInWithPassword(fixture.contas.administrador)
  exigir(!sessao.error && sessao.data.session, 'Sessão administrativa local recusada.')
  const perfil = await admin.rpc('crm_consultar_meu_perfil')
  exigir(!perfil.error && perfil.data === 'administrador','Perfil administrativo local não confirmado.')

  etapa = 'validação da sessão e da administração do grupo'
  process.env.WA_BAILEYS_VERSION = '2.3000.1056491763'
  const wa = createWhatsApp({ contaAutorizada:bot, pasta:authDir })
  try {
    wa.start()
    await wa.waitOpen(120000)
    const grupos = createBaileysGroupCreationAdapter(wa)
    const meta = await grupos.consultarGrupo(jid)
    exigir(meta.subject === nomeGrupo && grupos.identificarAdministrador(meta), 'Grupo F04-B ou conta administradora não confirmados.')
  } finally {
    await wa.stop()
  }
  console.log('[OK] Vínculo CRM, modelo coletivo, sessão autenticada, conta administradora do grupo e identidades locais confirmados.')
  if (somentePreflight) return

  etapa = 'autorização interativa'
  exigir(process.stdin.isTTY, 'Execute em um PowerShell interativo.')
  const rl = createInterface({input:process.stdin,output:process.stdout})
  try {
    const resposta = await rl.question('[ATENÇÃO] Autoriza enviar 1 comunicado de homologação ao grupo vinculado à turma? Digite AUTORIZO F07-C: ')
    exigir(resposta.trim() === 'AUTORIZO F07-C', 'Envio não autorizado.')
  } finally {
    rl.close()
  }
  etapa = 'enfileiramento idempotente'
  const fila = await admin.rpc('enfileirar_comunicado_turma',{p_turma_id:turma,p_modelo:modelo,p_pedido:'fe4eb434-af66-4b2f-a305-2655d55fcc04'})
  exigir(!fila.error && /^[0-9a-f-]{36}$/.test(fila.data), 'A fila recusou o comunicado F07-C.')
  const id = fila.data
  etapa = 'envio pelo worker de notificações'
  const pasta = join(logs,'F07-C-' + randomUUID())
  await mkdir(pasta)
  const chaveJournal = randomBytes(32).toString('hex')
  await writeFile(join(pasta,'journal.key'),chaveJournal,{mode:0o600,flag:'wx'})
  const env = Object.fromEntries(Object.entries(process.env).filter(([k]) => !/^(SUPABASE_|WORKER_|WA_|ENVIO_|MAGIKA_)/i.test(k)))
  const resultado = spawnSync(process.execPath,[fileURLToPath(new URL('../../src/worker.js',import.meta.url))],{
    timeout:210000, encoding:'utf8',env:{...env,...cfg,
      WA_AUTH_DIR:authDir,WA_CONTA_AUTORIZADA:bot,WA_BAILEYS_VERSION:'2.3000.1056491763',WA_DEDICADO_CONFIRMADO:'SIM',
      WORKER_MODE:'PRODUCAO',WORKER_LIMIT:'1',WORKER_CONFIRMA_PRODUCAO:'SIM',MAGIKA_COMUNICADO_ALVO:id,
      WA_NOTIFICACAO_JOURNAL_DIR:pasta,WA_NOTIFICACAO_JOURNAL_HMAC:chaveJournal}
  })
  etapa = 'confirmação do resultado no banco local'
  const registro = JSON.parse(sql(`select to_jsonb(v) from (select status, id_externo, enviada_em, aceite_transporte_em, destinatario_tipo,
    destino_grupo_jid, solicitado_por is not null as autor_registrado, tentativas
    from public.notificacoes where id='${id}') v;`))
  await writeFile(join(pasta,'resultado.json'),JSON.stringify({notificacaoId:id,estado:'NO-GO',...registro},null,2))
  console.log('[INFO] Diretório de evidências: ' + pasta)
  exigir(resultado.status === 0 && registro.status === 'enviada' && registro.id_externo && registro.aceite_transporte_em && registro.tentativas === 1 &&
    registro.destino_grupo_jid === jid && registro.autor_registrado, 'Aceite do WhatsApp não comprovado. Consulte o journal antes de qualquer nova tentativa.')
  console.log('[SUCESSO] 1 comunicado aceito pelo WhatsApp e registrado no banco. Entrega e leitura não verificadas.')
}

try {
  await executar()
} catch (erro) {
  if (etapa === 'autorização interativa') console.error('[BLOQUEADO] F07-C sem autorização confirmada.')
  else console.error(`[ERRO] ${etapa}. ${erro.message}`)
  process.exitCode = 1
} finally {
  if (admin) await encerrarClienteWorkerOperacional(admin).catch(() => {})
  console.log('[BLOQUEADO] Liberação para produção: NO-GO.')
}
