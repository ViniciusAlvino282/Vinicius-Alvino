import { LIMITE_LOTE_WHATSAPP } from './limitesGrupoWhatsApp.js'
import { randomUUID } from 'node:crypto'
import { comClienteIntegracao } from './controleIntegracao.js'
import { comporNomeCriacao, criarJournalCriacao, gerarReferenciaCriacao } from './journalCriacaoGrupo.js'
import { criarTransporteWhatsAppSimulado } from './transporteWhatsAppSimulado.js'
import { criarAdaptadorWhatsAppSimulado } from './whatsappSimuladoPersistente.js'

const uuid = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/
const comandosMutacao = {
  inclusao: ['reivindicar_inclusao_integracao','transicionar_inclusao_integracao','finalizar_inclusao_integracao','adicionar','presente'],
  remocao: ['reivindicar_remocao_integracao','transicionar_remocao_integracao','finalizar_remocao_integracao','remover','ausente']
}
const reconciliacoes = new Map([
  ['criacao','reconciliar_criacao_integracao'],
  ['inclusao','reconciliar_inclusao_integracao'],
  ['remocao','reconciliar_remocao_integracao']
])

function exigirUuid(valor) {
  if (!uuid.test(valor ?? '')) throw new Error('Identificador de integração inválido.')
  return valor
}

function pnElegivel(telefone) {
  const texto = String(telefone ?? '').trim()
  const digitos = texto.replace(/[^0-9]/g,'')
  if (!/^[+]?[0-9() .-]+$/.test(texto) || !/^[1-9][0-9]{7,14}$/.test(digitos) ||
    (!texto.startsWith('+') && digitos.length < 12)) throw new Error('PN cadastrado inelegível.')
  return digitos + '@s.whatsapp.net'
}

function rpcPorExecucao(cliente, execucaoId) {
  return async (nome, parametros = {}) => {
    const { data, error } = await cliente.rpc(nome, { ...parametros, p_execucao_id: execucaoId })
    if (error) throw new Error('RPC restrita recusada.')
    return data
  }
}

function transporteDoWorker(ambiente, config) {
  if (ambiente.WA_AUTH_DIR || ambiente.WA_PESSOAL_AUTORIZADO === 'SIM' ||
    ambiente.WA_DEDICADO_CONFIRMADO === 'SIM' || ambiente.WORKER_CONFIRMA_PRODUCAO === 'SIM') {
    throw new Error('Ambiente de integração contém configuração de WhatsApp operacional.')
  }
  return criarTransporteWhatsAppSimulado(config)
}

async function preservarEstado(rpc, finalizar, parametros, iniciou, provaDisponivel = false) {
  try {
    const alterada = await rpc(finalizar, {
      ...parametros, p_status: iniciou ? 'indeterminada' : 'falha',
      p_erro: provaDisponivel ? 'Aguarda confirmação administrativa por prova persistida.'
        : 'Processamento simulado interrompido.'
    })
    return alterada === true ? (iniciou ? 'indeterminada' : 'falha') : 'estado_nao_confirmado'
  } catch {
    return 'estado_nao_confirmado'
  }
}

export async function executarMutacaoIntegracao(tipo, {
  ambiente, execucaoId, operacaoId, compensacao = false, transporte: config
}, carregarCliente) {
  exigirUuid(execucaoId)
  if (tipo !== 'inclusao' && tipo !== 'remocao') throw new Error('Mutação indisponível.')
  if (compensacao && tipo !== 'inclusao') throw new Error('Compensação exige inclusão.')
  if (!compensacao) exigirUuid(operacaoId)
  const transporte = transporteDoWorker(ambiente, config)
  const [reivindicar, transicionar, finalizar, acao, presenca] = comandosMutacao[tipo]
  return comClienteIntegracao(ambiente, async cliente => {
    const rpc = rpcPorExecucao(cliente, execucaoId)
    if (await rpc('verificar_execucao_integracao') !== true) throw new Error('Execução indisponível.')
    const id = compensacao && tipo === 'inclusao' ? await rpc('proxima_compensacao_integracao') : operacaoId
    if (id == null) return { status: 'sem_operacao' }
    exigirUuid(id)
    const worker = { p_worker_id: randomUUID(), p_operacao_id: id }
    const [reserva] = await rpc(reivindicar, worker)
    if (!reserva) return { status: 'sem_operacao' }
    if (reserva.operacao_id !== id) throw new Error('Reivindicação incompatível.')
    const lease = { ...worker, p_lease_token: exigirUuid(reserva.lease_token) }
    const fase = (p_fase, p_jid) => rpc(transicionar, { ...lease, p_fase, p_jid })
    let iniciou = false
    try {
      if ((await transporte.consultar(execucaoId, reserva.grupo_jid))?.id !== reserva.grupo_jid) {
        throw new Error('Grupo simulado indisponível.')
      }
      const pn = pnElegivel(reserva.aluno_telefone)
      if (await fase('autorizar',pn) !== true) throw new Error('Autorização indisponível.')
      iniciou = true
      if (await fase('iniciar',pn) !== true) {
        iniciou = false
        throw new Error('Marcador recusado.')
      }
      const efeito = await transporte.alterar(execucaoId,id,acao)
      const eventoId = exigirUuid(efeito?.eventoId)
      if (await fase('retorno',null) !== true) throw new Error('Retorno recusado.')
      const prova = await transporte.observar(execucaoId,id)
      if (prova?.eventoId !== eventoId || prova.presenca !== presenca) throw new Error('Prova inconclusiva.')
      const observacaoId = exigirUuid(prova.observacaoId)
      const status = await preservarEstado(rpc,finalizar,lease,true,true)
      return { status, operacaoId: id, observacaoId, eventoId }
    } catch {
      return { status: await preservarEstado(rpc,finalizar,lease,iniciou), operacaoId: id }
    }
  }, carregarCliente)
}

export async function executarCriacaoIntegracao({
  ambiente, execucaoId, turmaId, maxParticipantes = 1, transporte: config, journal: configJournal
}, carregarCliente) {
  exigirUuid(execucaoId)
  exigirUuid(turmaId)
  if (!Number.isInteger(maxParticipantes) || maxParticipantes < 1 || maxParticipantes > LIMITE_LOTE_WHATSAPP) {
    throw new Error('Limite de participantes inválido.')
  }
  const transporte = transporteDoWorker(ambiente,config)
  const journal = criarJournalCriacao({ ...configJournal, ambiente: 'INTEGRACAO', execucaoId })
  const conta = configJournal.conta
  return comClienteIntegracao(ambiente, async cliente => {
    const rpc = rpcPorExecucao(cliente,execucaoId)
    if (await rpc('verificar_execucao_integracao') !== true) throw new Error('Execução indisponível.')
    const adapter = criarAdaptadorWhatsAppSimulado({ execucaoId, conta, transporte, journal,
      localizarEfeito: (_escopo,p_operacao_id) => rpc('localizar_efeito_criacao_integracao',{ p_operacao_id })
    })
    const worker = { p_worker_id: randomUUID(), p_turma_id: turmaId }
    const multipla = maxParticipantes>1
    const dados = await rpc(multipla ? 'reservar_criacao_grupo_whatsapp_multipla_integracao'
      : 'reservar_criacao_grupo_whatsapp_integracao', {
      ...worker, p_lease_segundos: 240, ...(multipla && { p_max_participantes: maxParticipantes })
    })
    const reserva = Array.isArray(dados) ? dados[0] : dados
    if (reserva?.status !== 'reserva_adquirida') return { status: reserva?.status ?? 'sem_operacao' }
    const operacaoId = exigirUuid(reserva.operacao_id)
    const lease = { p_worker_id: worker.p_worker_id, p_operacao_id: operacaoId, p_lease_token: exigirUuid(reserva.lease_token) }
    let iniciou = false
    try {
      const validacao = await rpc('validar_primeiro_aluno_criacao_grupo_whatsapp_integracao',lease)
      const primeiro = Array.isArray(validacao) ? validacao[0] : validacao
      if (!primeiro?.jid) throw new Error('Reserva inelegível.')
      const p_referencia = gerarReferenciaCriacao()
      const p_nome = comporNomeCriacao(reserva.nome_grupo,p_referencia)
      if (await rpc('preparar_correlacao_criacao_whatsapp_integracao', {
        ...lease, p_referencia, p_nome, p_conta: conta, p_ambiente: 'INTEGRACAO'
      }) !== 'preparado') throw new Error('Correlação indisponível.')
      await transporte.consultar(execucaoId,`mg-int-${operacaoId}@g.us`)
      iniciou = true
      if (await rpc('marcar_inicio_criacao_grupo_whatsapp_integracao',lease) !== true) {
        iniciou = false
        throw new Error('Marcador recusado.')
      }
      const efeito = await adapter.criarGrupo(p_nome,[],{ operacaoId })
      if (await rpc('registrar_grupo_criado_integracao', {
        ...lease, p_whatsapp_group_jid: efeito.id, p_referencia, p_conta: conta
      }) !== true) throw new Error('Registro de JID recusado.')
      const prova = await transporte.observarCriacao(execucaoId,operacaoId)
      if (prova?.eventoId !== efeito.eventoId) throw new Error('Prova incompatível.')
      const observacaoId = exigirUuid(prova.observacaoId)
      const persistida = await rpc('marcar_indeterminada_criacao_integracao',{
        ...lease,p_motivo:'Aguarda confirmação administrativa por prova persistida.'
      })
      return { status: persistida === true ? 'indeterminada' : 'estado_nao_confirmado',
        operacaoId, observacaoId, grupoJid: efeito.id, eventoId: efeito.eventoId }
    } catch {
      let persistida
      try {
        persistida = await rpc(iniciou ? 'marcar_indeterminada_criacao_integracao'
          : 'marcar_falha_criacao_grupo_whatsapp_integracao', {
          ...lease, p_motivo: 'Processamento simulado interrompido.'
        })
      } catch {}
      return { status: persistida === true ? (iniciou ? 'indeterminada' : 'falha') : 'estado_nao_confirmado', operacaoId }
    }
  }, carregarCliente)
}

export function confirmarWorkerIntegracao(tipo, { ambiente, execucaoId, operacaoId, observacaoId }, carregarCliente) {
  exigirUuid(execucaoId)
  const rpc = reconciliacoes.get(tipo)
  if (!rpc) throw new Error('Reconciliação indisponível.')
  const parametros = { p_operacao_id: exigirUuid(operacaoId), p_observacao_id: exigirUuid(observacaoId) }
  return comClienteIntegracao(ambiente, cliente => rpcPorExecucao(cliente,execucaoId)(rpc,parametros), carregarCliente)
}

export function recuperarCriacaoIntegracao({
  ambiente, execucaoId, operacaoId, transporte: config, journal: configJournal
}, carregarCliente) {
  exigirUuid(execucaoId)
  exigirUuid(operacaoId)
  const transporte = transporteDoWorker(ambiente,config)
  const journal = criarJournalCriacao({ ...configJournal, ambiente: 'INTEGRACAO', execucaoId })
  return comClienteIntegracao(ambiente, async cliente => {
    const rpc = rpcPorExecucao(cliente,execucaoId)
    if (await rpc('verificar_execucao_integracao') !== true) throw new Error('Execução indisponível.')
    const adapter = criarAdaptadorWhatsAppSimulado({ execucaoId, conta: configJournal.conta, transporte, journal,
      localizarEfeito: (_escopo,p_operacao_id) => rpc('localizar_efeito_criacao_integracao',{ p_operacao_id })
    })
    const efeito = await adapter.recuperarEfeito(operacaoId)
    if (!efeito) return { status: 'prova_indisponivel' }
    const status = await rpc('recuperar_jid_criacao_integracao', {
      p_operacao_id: operacaoId, p_namespace_id: efeito.namespaceId, p_evento_id: efeito.eventoId
    })
    return { status, efeito }
  }, carregarCliente)
}
