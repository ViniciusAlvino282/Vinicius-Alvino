
import { autenticarWorkerOperacional, clienteRpcWorkerOperacional, encerrarClienteWorkerOperacional } from './autenticacaoWorkerOperacional.js'
import { isAbsolute } from 'node:path'
import { pathToFileURL } from 'node:url'
import { classificarParticipantesIniciais, createBaileysGroupCreationAdapter } from './baileysCriacaoGrupo.js'
import { journalOperacional } from './correlacaoCriacaoGrupo.js'

export async function recuperarCriacaoGrupo({ supabase, adapter, journal, operacaoId, ambiente, executorId }) {
  const { data: evidencia, error } = await supabase.rpc('consultar_recuperacao_criacao_worker', {
    p_operacao_id: operacaoId, p_worker_id: executorId
  })
  if (error || !evidencia?.operacao || !Array.isArray(evidencia.participantes)) {
    throw new Error('Operacao indisponivel.')
  }
  const { operacao: op, participantes: reservados } = evidencia
  const multipla = reservados.length > 0
  const participantes = (multipla ? reservados : op.primeiro_jid_planejado ?
    [{ aluno_id: op.primeiro_aluno_id, jid_planejado: op.primeiro_jid_planejado }] : [])
    .map(p => ({ aluno_id: p.aluno_id, jid: p.jid_planejado }))

  let registro
  let motivo
  let detalhe
  if (!op.chamada_externa_iniciada_em) motivo = 'sem_marcador'
  else if (!op.conta_criacao) motivo = 'operacao_legada'
  else if (adapter.contaCriacao() !== op.conta_criacao) motivo = 'conta_divergente'
  else {
    try { registro = await journal.ler(op.id) } catch { motivo = 'journal_invalido' }
  }

  const divergente = registro && (registro.turmaId !== op.turma_id || registro.conta !== op.conta_criacao ||
    registro.referencia !== op.referencia_criacao || registro.nome !== op.nome_enviado ||
    (op.whatsapp_group_jid && op.whatsapp_group_jid !== registro.jid))
  const jid = registro?.jid ?? op.whatsapp_group_jid
  if (!motivo && !divergente && jid) {
    try { detalhe = await adapter.consultarGrupo(jid) } catch { motivo = 'metadados_indisponiveis' }
    if (detalhe?.id !== jid) motivo = 'metadados_indisponiveis'
  }

  let triagem = { motivo: motivo ?? 'consulta_direta', candidatos: [] }
  if (!detalhe && !divergente && !motivo && op.chamada_externa_iniciada_em) {
    try {
      triagem = await adapter.investigarCriacaoSemJid({ operacaoId, inicio: op.chamada_externa_iniciada_em,
        nome: op.nome_grupo, participantes, referencia: op.referencia_criacao })
    } catch { triagem.motivo = 'consulta_indisponivel' }
  }
  const bot = detalhe && adapter.identificarAdministrador(detalhe)
  const presenca = detalhe ? classificarParticipantesIniciais(detalhe, participantes) : []
  triagem.bot_admin = Boolean(bot)
  triagem.presenca = presenca.map(p => p.status)
  const { data: decisao, error: erroRecuperacao } = await supabase.rpc('recuperar_jid_criacao_whatsapp', {
    p_operacao_id: operacaoId, p_executor_id: executorId, p_ambiente: ambiente,
    p_journal: (divergente || (!motivo && detalhe?.id === jid)) ? registro ?? null : null, p_triagem: triagem
  })
  if (erroRecuperacao) throw new Error('Falha ao registrar investigacao.')
  const permiteReconciliar = ['jid_recuperado','jid_ja_persistido'].includes(decisao) ||
    (decisao === 'jid_preexistente' && op.status === 'indeterminada' && !registro &&
      !motivo && jid === op.whatsapp_group_jid)
  if (!permiteReconciliar || op.status === 'concluida' || !bot ||
      !presenca.some(p => p.status === 'presente') || presenca.some(p => p.status === 'inconclusivo')) {
    return { decisao, reconciliacao: null }
  }

  const resultado = { consulta_conclusiva: true, grupo_encontrado: true, grupo_jid: jid,
    addressing_mode: detalhe.addressingMode, bot }
  const parametros = { p_operacao_id: operacaoId, p_resultado: resultado }
  if (multipla) resultado.participantes = presenca
  else {
    resultado.participante_inicial_confirmado = true
    resultado.participante_jid_planejado = op.primeiro_jid_planejado
    resultado.aluno_id = op.primeiro_aluno_id
    resultado.quantidade_participantes = detalhe.participants.length
    parametros.p_grupo_encontrado = true
    parametros.p_whatsapp_group_jid = jid
  }
  const { data, error: falha } = await supabase.rpc(multipla ? 'reconciliar_criacao_grupo_whatsapp_multipla' :
    'reconciliar_criacao_grupo_whatsapp', parametros)
  return { decisao, reconciliacao: falha ? 'bloqueada_ou_resposta_indisponivel' : data }
}

async function main() {
  const operacaoId = process.argv[2]
  const ambiente = process.env.WORKER_CRIACAO_MODE
  if (!/^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i.test(operacaoId ?? '') ||
      ambiente !== 'PRODUCAO' || process.env.WA_RECUPERACAO_CONFIRMA !== 'SIM' ||
      !process.env.WA_CONTA_AUTORIZADA || !isAbsolute(process.env.WA_AUTH_DIR ?? '') ||
      !process.env.WORKER_OPERACIONAL_ID) {
    throw new Error('Configuracao de recuperacao incompleta.')
  }
  const journal = journalOperacional(ambiente)
  const { createWhatsApp } = await import('./whatsapp.js')
  const executorId = process.env.WORKER_OPERACIONAL_ID
  const supabase = clienteRpcWorkerOperacional(
    await autenticarWorkerOperacional(process.env, 'criacao', { recuperacao: true }), executorId)
  const wa = createWhatsApp({ permitirPareamento: false })
  const encerrar = () => wa.stop().catch(() => { process.exitCode = 1 })
  process.once('SIGINT', encerrar)
  process.once('SIGTERM', encerrar)
  try {
    const acesso = await supabase.rpc('consultar_recuperacao_criacao_worker', {
      p_operacao_id: operacaoId, p_worker_id: executorId
    })
    if (acesso.error || !acesso.data?.operacao) throw new Error('Recuperacao operacional indisponivel.')
    wa.start()
    await wa.waitOpen(120000)
    const resultado = await recuperarCriacaoGrupo({ supabase, journal,
      adapter: createBaileysGroupCreationAdapter(wa), operacaoId, ambiente, executorId })
    console.log(JSON.stringify(resultado))
  } finally {
    process.off('SIGINT', encerrar)
    process.off('SIGTERM', encerrar)
    await Promise.allSettled([wa.stop(), encerrarClienteWorkerOperacional(supabase)])
  }
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  main().catch(() => {
    console.error('Recuperacao interrompida. Consulte a configuracao e o historico de investigacoes.')
    process.exitCode = 1
  })
}
