import { executarLotesParticipantes, idsLoteParticipantes } from './loteParticipantesWhatsApp.js'
import { autenticarWorkerOperacional, clienteRpcWorkerOperacional, encerrarClienteWorkerOperacional } from './autenticacaoWorkerOperacional.js'

import { randomUUID } from 'node:crypto'
import { simularMutacaoGrupo } from './simulacaoMutacaoGrupo.js'
import { isAbsolute } from 'node:path'
import { transicionarMutacao } from './mutacaoWhatsApp.js'
import { createBaileysGroupAdapter, normalizarTelefone } from './baileysGrupos.js'
import { identificarResultadoBaileys, resumirErroInclusao, resumirRetornoBaileys } from './diagnosticoInclusaoBaileys.js'
import { pathToFileURL } from 'node:url'
import { executarMutacaoIntegracao } from './workersIntegracao.js'
import { executarWorkerIntegracaoCli } from './workerIntegracaoCli.js'
export const executarInclusaoIntegracao = (opcoes, carregarCliente) => executarMutacaoIntegracao('inclusao',opcoes,carregarCliente)

const entradaDireta = Boolean(process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href)

const env = process.env

const mode = (env.WORKER_INCLUSAO_MODE || 'SIMULACAO')
  .trim()
  .toUpperCase()

const limit = Number.parseInt(env.WORKER_INCLUSAO_LIMIT || '1', 10)
let operacaoId = (env.WORKER_INCLUSAO_OPERACAO_ID || '').trim().toLowerCase()
const consumirCompensacoes = env.WORKER_INCLUSAO_COMPENSACOES === 'SIM'
const workerId = mode === 'PRODUCAO' ? env.WORKER_OPERACIONAL_ID : randomUUID()

function loteValido(valor) {
  try {
    idsLoteParticipantes(valor)
    return true
  } catch {
    return false
  }
}
function sair(mensagem) {
  console.error(mensagem)
  process.exit(1)
}

function criarJidTelefone(valor) {
  const telefone = normalizarTelefone(valor)

  if (!telefone) return null

  return `${telefone}@s.whatsapp.net`
}

// Mascara telefones e JIDs de usuários.
// Preserva identificadores de grupos para permitir o diagnóstico.
function mascararIdentificador(valor) {
  if (valor === null || valor === undefined) return null

  const texto = String(valor)

  if (texto.endsWith('@g.us')) {
    return texto
  }

  const correspondencia = texto.match(
    /^(\+?)(\d+)(@(s\.whatsapp\.net|lid))?$/i
  )

  if (!correspondencia) {
    return '[IDENTIFICADOR REDIGIDO]'
  }

  const [, sinal, digitos, dominio] = correspondencia

  const quantidadeVisivelInicio = Math.min(
    4,
    Math.max(0, digitos.length - 2)
  )

  const quantidadeVisivelFinal = Math.min(2, digitos.length)

  const inicio = digitos.slice(0, quantidadeVisivelInicio)
  const final = digitos.slice(-quantidadeVisivelFinal)

  const quantidadeMascarada =
    digitos.length - inicio.length - final.length

  const mascara = '*'.repeat(Math.max(1, quantidadeMascarada))

  return `${sinal}${inicio}${mascara}${final}${dominio || ''}`
}

// Converte o retorno do Baileys para um formato seguro de registro.
// Limita profundidade, quantidade de campos e tamanho das strings.
// Preserva attrs.error e mascara identificadores pessoais.
if (entradaDireta) {
  if (!['SIMULACAO', 'INTEGRACAO', 'PRODUCAO'].includes(mode)) {
    sair('WORKER_INCLUSAO_MODE deve ser SIMULACAO, INTEGRACAO ou PRODUCAO.')
  }

  if (!Number.isInteger(limit) || limit !== 1) {
    sair('WORKER_INCLUSAO_LIMIT deve ser exatamente 1.')
  }

  if (
    mode === 'PRODUCAO' && !(consumirCompensacoes && !operacaoId) &&
    !loteValido(operacaoId)
  ) {
    sair('Informe um WORKER_INCLUSAO_OPERACAO_ID válido.')
  }

  if (
    mode === 'PRODUCAO' &&
    (
      env.WORKER_INCLUSAO_CONFIRMA_ADICAO !== 'SIM' ||
      env.WORKER_CONFIRMA_PRODUCAO !== 'SIM'
    )
  ) {
    sair('Produção bloqueada. Confirme explicitamente as duas variáveis de segurança.')
  }

  if (mode === 'PRODUCAO') {
    const authDir = (env.WA_AUTH_DIR || '').trim()

    if (!(env.WA_DEDICADO_CONFIRMADO === 'SIM' || env.WA_PESSOAL_AUTORIZADO === 'SIM')) {
      sair('Produção bloqueada. Defina WA_DEDICADO_CONFIRMADO=SIM para um número dedicado ou WA_PESSOAL_AUTORIZADO=SIM para uma conta pessoal explicitamente autorizada.')
    }

    if (!authDir || !isAbsolute(authDir) || authDir === './auth_info_baileys') {
      sair('Produção bloqueada. WA_AUTH_DIR deve apontar para um diretório absoluto da sessão autorizada.')
    }
  }
}

let supabase
let wa = null
let adapter = null
let encerrando = false

async function rpc(nome, parametros) {
  const { data, error } = await supabase.rpc(nome, parametros)

  if (error) throw error

  return data
}

async function finalizarOperacao(
  op,
  status,
  erro,
  resultado = {},
  reagendarSegundos = 300
) {
  const data = await rpc('finalizar_operacao_grupo_whatsapp', {
    p_operacao_id: op.operacao_id,
    p_worker_id: workerId,
    p_lease_token: op.lease_token,
    p_status: status,
    p_erro: erro,
    p_resultado: resultado,
    p_reagendar_em_segundos: reagendarSegundos
  })

  if (data !== true) {
    throw new Error('O Supabase não confirmou a finalização da operação.')
  }
}

async function confirmarInclusao(op, resultado) {
  const data = await rpc('confirmar_inclusao_grupo_whatsapp', {
    p_operacao_id: op.operacao_id,
    p_worker_id: workerId,
    p_lease_token: op.lease_token,
    p_id_externo: null,
    p_resultado: resultado
  })

  if (!data?.length) {
    throw new Error('O Supabase não retornou a confirmação da inclusão.')
  }

  return data[0]
}

async function validarBancoAntesDaInclusao(op) {
  const tiposPermitidos = ['primeira_concessao', 'renovacao', 'reinsercao']

  if (!tiposPermitidos.includes(op.tipo_concessao)) {
    return { valido: false, motivo: 'Tipo de concessão ausente ou inválido.' }
  }

  const contexto = await rpc('consultar_operacao_participacao_worker', {
    p_operacao_id: op.operacao_id,
    p_worker_id: workerId,
    p_lease_token: op.lease_token,
    p_finalidade: 'inclusao'
  })
  if (
    !contexto?.grupo_disponivel ||
    (op.grupo_jid && contexto.grupo_jid !== op.grupo_jid) ||
    !/^\d+(?:-\d+)?@g\.us$/.test(contexto.grupo_jid)
  ) {
    return { valido: false, motivo: 'Grupo indisponivel para operacao.' }
  }

  if (!contexto.telefone) {
    return { valido: false, motivo: 'Aluno sem telefone cadastrado.' }
  }
  const telefone = normalizarTelefone(contexto.telefone)
  if (!telefone) return { valido: false, motivo: 'Telefone do aluno inválido.' }
  if (op.aluno_telefone && normalizarTelefone(op.aluno_telefone) !== telefone) {
    return { valido: false, motivo: 'O telefone do aluno foi alterado após a criação da operação.' }
  }

  if (op.tipo_concessao === 'reinsercao') {
    if (op.pagamento_id || op.matricula_id || !op.periodo_origem_id) {
      return { valido: false, motivo: 'Reinserção exige período original e não admite pagamento ou matrícula.' }
    }

    if (!contexto.periodo_origem_vigente) {
      return { valido: false, motivo: 'Período original não pertence ao aluno/grupo ou não está vigente.' }
    }
  }

  return {
    valido: true,
    tipoConcessao: op.tipo_concessao,
    telefone,
    jid: criarJidTelefone(telefone),
    grupoJid: contexto.grupo_jid
  }
}
async function prepararInclusao(op, jid) {
  if (op.tipo_concessao === 'primeira_concessao') {
    const decisao = await rpc('validar_primeira_concessao_antes_mutacao_whatsapp', {
      p_operacao_id: op.operacao_id,
      p_worker_id: workerId,
      p_lease_token: op.lease_token,
      p_jid: jid
    })
    if (decisao?.autorizada === true) return true
    if (decisao?.autorizada !== false) throw new Error('Preflight de primeira concessao sem resposta conclusiva.')
    await finalizarOperacao(op, 'falha', 'Primeira concessao deixou de ser elegivel antes da mutacao.',
      { chamada_externa_iniciada: false, motivo: decisao.motivo }, 300)
    return false
  }
  if (op.tipo_concessao !== 'renovacao') return true
  for (let tentativa = 0; tentativa < 2; tentativa++) {
    const decisao = await rpc('validar_renovacao_antes_mutacao_whatsapp', {
      p_operacao_id: op.operacao_id,
      p_worker_id: workerId,
      p_lease_token: op.lease_token
    })
    if (decisao?.autorizada === false) {
      console.log('Renovacao encaminhada para analise administrativa.')
      return false
    }
    const validade = Date.parse(decisao?.valida_ate)
    if (decisao?.autorizada !== true || !Number.isFinite(validade)) {
      throw new Error('Validacao da renovacao sem resposta conclusiva.')
    }
    if (validade > Date.now()) return true
  }
  throw new Error('Prazo contratual esgotado antes da mutacao.')
}

async function processarOperacao(op) {
  let chamadaExternaIniciada = false
  let evidenciaExternaConcluida = false
  let retornoBaileys = null
  let etapa = 'antes_da_mutacao'
  let modoEnderecamento = null
  let motivoRetorno = null
  let bloqueadaAdministrativamente = false
  let validacao

  const rotulo =
    `${op.operacao_id} | aluno ${op.aluno_id} | grupo ${op.grupo_id}`

  console.log(`\nAnalisando inclusão: ${rotulo}`)

  try {
    if (encerrando) {
      await finalizarOperacao(
        op,
        'falha',
        'Worker encerrado antes de iniciar a operação.',
        {},
        60
      )
      return
    }

    validacao = await validarBancoAntesDaInclusao(op)

    if (!validacao.valido) {
      await finalizarOperacao(
        op,
        'falha',
        validacao.motivo,
        { bloqueada_antes_do_whatsapp: true },
        86400
      )

      console.log(`Inclusão bloqueada: ${validacao.motivo}`)
      return
    }

    if (!await prepararInclusao(op, validacao?.jid)) return

    const estado = await adapter.consultarGrupo(
      validacao.grupoJid,
      validacao.telefone
    )

    if (
      estado.statusIdentificacao === 'conflito' ||
      estado.statusIdentificacao === 'multipla' ||
      estado.encontrados.length > 1
    ) {
      await finalizarOperacao(
        op,
        'falha',
        'A identificação do aluno corresponde a múltiplos participantes ou possui conflito entre identificadores.',
        {
          identificacao_ambigua: Boolean(estado.identificacaoAmbigua),
          conflito_identificacao: Boolean(estado.conflitoIdentificacao)
        },
        86400
      )

      console.log('Inclusão bloqueada: identificação ambígua.')
      return
    }

    if (consumirCompensacoes && (!estado.botAdministrador ||
        (estado.statusIdentificacao === 'ausente' && !estado.listaComparavelNoModo))) {
      await finalizarOperacao(op, 'falha', 'Compensacao sem administracao ou identidade conclusiva.',
        { chamada_externa_iniciada: false, exige_analise_administrativa: true }, 86400)
      return
    }

    if (
      estado.statusIdentificacao === 'inequivoca' &&
      estado.encontrados.length === 1 &&
      estado.alvoAindaPresente
    ) {
      if (!await prepararInclusao(op, validacao?.jid)) return
      evidenciaExternaConcluida = true

      etapa = 'confirmacao_banco'
      const confirmacao = await confirmarInclusao(op, {
        consulta_conclusiva: true,
        membro_encontrado: true,
        membro_ja_estava_no_grupo: true,
        aluno_ausente_antes_da_inclusao: false,
        consulta_whatsapp_confirmada: true,
        bot_administrador: estado.botAdministrador,
        quantidade_participantes: estado.quantidade,
        participantes_sem_telefone: estado.participantesSemTelefone
      })

      console.log(
        '[OK] Participante já presente. A operação foi confirmada no banco sem nova inclusão.'
      )

      console.log(
        `[INFO] Vigência do acesso confirmado: ${confirmacao.inicio_em} a ${confirmacao.termina_em}.`
      )

      return
    }

    if (
      estado.statusIdentificacao !== 'ausente' ||
      estado.encontrados.length > 0 ||
      estado.alvoAindaPresente
    ) {
      await finalizarOperacao(
        op,
        'falha',
        'A presença do aluno não pôde ser identificada com segurança.',
        { presenca_ambigua: true },
        86400
      )

      console.log('Inclusão bloqueada: presença ambígua.')
      return
    }

    if (!estado.botAdministrador) {
      await finalizarOperacao(
        op,
        'falha',
        'O número conectado não foi identificado como administrador do grupo.',
        { bot_administrador: false },
        86400
      )

      console.log('Inclusão bloqueada: bot não é administrador.')
      return
    }

    const participanteJid = validacao.jid

    if (
      !participanteJid ||
      !participanteJid.endsWith('@s.whatsapp.net')
    ) {
      await finalizarOperacao(
        op,
        'falha',
        'Não foi possível gerar um JID telefônico válido.',
        { identificador_telefonico_indisponivel: true },
        86400
      )

      console.log('Inclusão bloqueada: JID inválido.')
      return
    }

    if (encerrando) {
      await finalizarOperacao(
        op,
        'falha',
        'Worker encerrado antes da chamada ao WhatsApp.',
        {},
        60
      )
      return
    }

    if (!await transicionarMutacao(rpc, op, workerId, 'autorizar', participanteJid)) {
      throw new Error('Inclusao sem autorizacao operacional.')
    }

    retornoBaileys = await adapter.adicionarParticipante(
      validacao.grupoJid,
      participanteJid,
      {
        podeEnviar: () => !encerrando && Date.parse(op.lease_expires_at) > Date.now(),
        onMutationStart: async ({ addressingMode } = {}) => {
          if (!await prepararInclusao(op, validacao?.jid)) {
            bloqueadaAdministrativamente = true
            throw new Error('Renovacao bloqueada antes da mutacao.')
          }
          const expiraEm = Date.parse(op.lease_expires_at)
          if (!Number.isFinite(expiraEm) || expiraEm <= Date.now()) {
            throw new Error('Lease inválido ou expirado antes da chamada externa.')
          }
          modoEnderecamento = ['lid', 'pn'].includes(addressingMode) ? addressingMode : null
          if (encerrando) throw new Error('Encerramento antes do marcador.')
          chamadaExternaIniciada = true
          if (!await transicionarMutacao(rpc, op, workerId, 'iniciar', participanteJid)) {
            chamadaExternaIniciada = false
            throw new Error('Marcador de inclusao rejeitado.')
          }
          if (expiraEm <= Date.now()) throw new Error('Lease expirou apos o marcador.')
          etapa = 'groupParticipantsUpdate'
        }
      }
    )

    if (!await transicionarMutacao(rpc, op, workerId, 'retorno')) {
      throw new Error('Nao foi possivel registrar o retorno da inclusao.')
    }
    etapa = 'validacao_retorno'
    const diagnosticoBaileys = identificarResultadoBaileys(retornoBaileys)
    const resumoBaileys = resumirRetornoBaileys(retornoBaileys)

    console.log('Retorno da inclusão pelo Baileys:')
    console.log(JSON.stringify(resumoBaileys, null, 2))

    if (!diagnosticoBaileys.confirmado) {
      motivoRetorno = diagnosticoBaileys.motivo
      throw new Error(motivoRetorno)
    }

    etapa = 'consulta_posterior'
    const verificacao = await adapter.consultarGrupo(
      validacao.grupoJid,
      validacao.telefone,
      participanteJid
    )

    if (
      verificacao.encontrados.length !== 1 ||
      !verificacao.alvoAindaPresente ||
      verificacao.statusIdentificacao !== 'inequivoca' ||
      verificacao.identificacaoAmbigua ||
      verificacao.conflitoIdentificacao
    ) {
      throw new Error(
        'Baileys retornou sucesso, mas a consulta posterior não comprovou a presença do aluno.'
      )
    }

    evidenciaExternaConcluida = true

    etapa = 'confirmacao_banco'
    const confirmacao = await confirmarInclusao(op, {
      consulta_conclusiva: true,
      consulta_whatsapp_confirmada: true,
      membro_encontrado: true,
      membro_ja_estava_no_grupo: false,
      aluno_ausente_antes_da_inclusao: true,
      retorno_baileys: resumoBaileys,
      consulta_posterior_confirmada: true,
      bot_administrador: true,
      participantes_sem_telefone: verificacao.participantesSemTelefone,
      quantidade_participantes_apos_inclusao: verificacao.quantidade
    })

    const modalidade = {
      primeira_concessao: 'Inclusão por primeira concessão de acesso',
      renovacao: 'Inclusão vinculada à renovação do acesso',
      reinsercao: 'Reinserção com concessão de acesso vigente'
    }[op.tipo_concessao] ?? 'Inclusão de participante'
    console.log(`[SUCESSO] ${modalidade} confirmada no WhatsApp e no banco.`)

    console.log(
      `[INFO] Vigência do acesso confirmado: ${confirmacao.inicio_em} a ${confirmacao.termina_em}.`
    )
  } catch (erro) {
    if (bloqueadaAdministrativamente) return
    const erroSeguro = resumirErroInclusao(erro)
    const diagnosticoErro = {
      etapa,
      modo_enderecamento: modoEnderecamento,
      ...erroSeguro,
      categoria: motivoRetorno ?? erroSeguro.categoria
    }
    const motivoRenovacao = /^Renovacao bloqueada: ([a-z_]+)[.]$/.exec(erro?.message)
    if (motivoRenovacao) diagnosticoErro.motivo_renovacao = motivoRenovacao[1]
    const codigo = diagnosticoErro.codigo_whatsapp
    const detalhe = `${etapa} (${diagnosticoErro.categoria})${codigo === null ? '' : ` [código WhatsApp ${codigo}]`}`
    console.error(`Erro na operação ${rotulo}:`, JSON.stringify(diagnosticoErro))

    try {
      if (motivoRenovacao && !chamadaExternaIniciada) {
        if (!await prepararInclusao(op, validacao?.jid)) return
        evidenciaExternaConcluida = false
      }
      if (chamadaExternaIniciada || evidenciaExternaConcluida) {
        await finalizarOperacao(
          op,
          'indeterminada',
          `A chamada externa foi iniciada, mas o resultado não pôde ser confirmado: ${detalhe}`,
          {
            exige_reconciliacao: true,
            diagnostico_erro: diagnosticoErro,
            retorno_baileys: resumirRetornoBaileys(retornoBaileys)
          }
        )

        console.error(
          'Resultado indeterminado. Não haverá nova tentativa automática.'
        )
      } else {
        await finalizarOperacao(
          op,
          'falha',
          `Falha antes da chamada ao WhatsApp: ${detalhe}`,
          { chamada_externa_iniciada: false, diagnostico_erro: diagnosticoErro },
          300
        )
      }
    } catch (erroFinalizacao) {
      console.error(
        'CRÍTICO: não foi possível registrar o resultado no Supabase:',
        JSON.stringify(resumirErroInclusao(erroFinalizacao))
      )
    }
  }
}

async function reivindicarOperacao(operacaoId) {
  console.log(`Reivindicando exclusivamente a operação: ${operacaoId}`)

  const operacoes = await rpc(
    'reivindicar_inclusao_especifica_grupo_whatsapp',
    {
      p_worker_id: workerId,
      p_operacao_id: operacaoId,
      p_lease_segundos: 240
    }
  )

  if (!operacoes?.length) return null

  if (operacoes.length !== 1) {
    throw new Error('A RPC retornou uma quantidade inesperada de operações.')
  }

  const op = operacoes[0]

  if (op.operacao_id !== operacaoId) {
    throw new Error('A operação retornada não corresponde ao ID autorizado.')
  }

  return op
}

async function cicloUnico(ids = [operacaoId.toLowerCase()]) {
  if (encerrando) return
  const reservas = await Promise.allSettled(ids.map(reivindicarOperacao))
  const operacoes = reservas.flatMap(r => r.status === 'fulfilled' && r.value ? [r.value] : [])
  if (operacoes.length) {
    try {
      if (encerrando) throw new Error('Encerramento solicitado.')
      wa.start()
      await wa.waitOpen(120000)
      if (!wa.isOpen()) throw new Error('WhatsApp indisponível após a abertura.')
    } catch (erro) {
      await Promise.allSettled(operacoes.map(op => finalizarOperacao(
        op, 'falha', 'Conexão WhatsApp indisponível antes da chamada externa.',
        { chamada_externa_iniciada: false, diagnostico_erro: resumirErroInclusao(erro) }, 300
      )))
      throw erro
    }
  }
  const resultados = await Promise.allSettled(operacoes.map(processarOperacao))
  const falha = [...reservas, ...resultados].find(r => r.status === 'rejected')
  if (falha) throw falha.reason
}
function encerrar() {
  if (encerrando) return

  encerrando = true
  console.log('\nEncerramento solicitado.')
}

if (entradaDireta && mode!=='INTEGRACAO') {
  process.on('SIGINT', encerrar)
  process.on('SIGTERM', encerrar)
}

async function main() {
  if (mode==='INTEGRACAO') {
    if (consumirCompensacoes && operacaoId) sair('INTEGRACAO bloqueada. Informe uma operação ou selecione a compensação.')
    await executarWorkerIntegracaoCli(executarInclusaoIntegracao,env,{operacaoId,compensacao:consumirCompensacoes})
    return
  }
  console.log(`WORKER DE INCLUSÃO - MODO ${mode}`)
  console.log(`Identificador: ${workerId}`)

  if (mode === 'SIMULACAO') {
    simularMutacaoGrupo('adicionar')
    return
  }

  supabase = clienteRpcWorkerOperacional(await autenticarWorkerOperacional(env, 'inclusao'), workerId)
  const { createWhatsApp } = await import('./whatsapp.js')

  if (consumirCompensacoes) {
    if (operacaoId) throw new Error('Informe uma operacao explicita ou habilite a fila de compensacao.')
    operacaoId = await rpc('proxima_compensacao_whatsapp', {})
    if (!operacaoId) {
      console.log('Nenhuma compensacao elegivel neste ciclo.')
      return
    }
  }

  console.log(`Operação autorizada: ${operacaoId}`)
  console.log('Modo de execução: ciclo único.')
  const ids = idsLoteParticipantes(operacaoId)

  wa = createWhatsApp({
    onLoggedOut: () => {
      console.error('Sessão encerrada. Reautentique o WhatsApp.')
      process.exitCode = 1
    }
  })

  adapter = createBaileysGroupAdapter(wa, { lote: ids.length > 1, tamanhoLote: env.MAGIKA_LOTE_ESTRITO === 'SIM' ? ids.length : undefined })

  try {
    await executarLotesParticipantes(ids, cicloUnico)
  } finally {
    await wa.stop()
    console.log('Ciclo único encerrado. Worker finalizado.')
  }
}

if (entradaDireta) {
  main()
    .catch(erro => {
      console.error('Erro fatal no worker de inclusão:', JSON.stringify(resumirErroInclusao(erro)))
      process.exitCode = 1
    })
    .finally(async () => {
      await Promise.allSettled([wa?.stop(), encerrarClienteWorkerOperacional(supabase)])
    })
}
