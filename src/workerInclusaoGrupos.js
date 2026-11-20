
import { randomUUID } from 'node:crypto'
import { isAbsolute } from 'node:path'
import { createClient } from '@supabase/supabase-js'

const env = process.env

const mode = (env.WORKER_INCLUSAO_MODE || 'SIMULACAO')
  .trim()
  .toUpperCase()

const limit = Number.parseInt(env.WORKER_INCLUSAO_LIMIT || '1', 10)
const operacaoId = (env.WORKER_INCLUSAO_OPERACAO_ID || '').trim()
const workerId = randomUUID()

function sair(mensagem) {
  console.error(mensagem)
  process.exit(1)
}

function normalizarTelefone(valor) {
  if (!valor) return null

  const digitos = String(valor)
    .split('@')[0]
    .split(':')[0]
    .replace(/\D/g, '')

  if (!digitos) return null

  if (digitos.length === 10 || digitos.length === 11) {
    return `55${digitos}`
  }

  if (digitos.length < 10 || digitos.length > 15) {
    return null
  }

  return digitos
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
function resumirValorSeguro(
  valor,
  profundidade = 0,
  vistos = new WeakSet(),
  chaveAtual = ''
) {
  if (valor === null || valor === undefined) return null

  const camposSensíveis =
    /authorization|token|secret|password|credential|private.?key|session|cookie|qr/i

  const camposIdentificadores =
    /(^jid$|remote.?jid|participant.*(jid|pn|lid)|sender.*(jid|pn|lid)|phone|telefone|^lid$)/i

  if (camposSensíveis.test(chaveAtual)) {
    return '[REDACTED]'
  }

  if (typeof valor === 'string') {
    if (
      camposIdentificadores.test(chaveAtual) ||
      /@s\.whatsapp\.net$|@lid$/i.test(valor)
    ) {
      return mascararIdentificador(valor)
    }

    return valor.slice(0, 1000)
  }

  if (
    typeof valor === 'number' ||
    typeof valor === 'boolean'
  ) {
    return valor
  }

  if (typeof valor === 'bigint') {
    return valor.toString()
  }

  if (typeof valor !== 'object') {
    return String(valor)
  }

  if (Buffer.isBuffer(valor)) {
    return {
      tipo: 'Buffer',
      bytes: valor.length
    }
  }

  if (ArrayBuffer.isView(valor)) {
    return {
      tipo: valor.constructor.name,
      bytes: valor.byteLength
    }
  }

  if (profundidade >= 5) {
    return '[Limite de profundidade]'
  }

  if (vistos.has(valor)) {
    return '[Referência circular]'
  }

  vistos.add(valor)

  if (valor instanceof Error) {
    return {
      tipo: 'Error',
      nome: valor.name,
      mensagem: valor.message,
      codigo: valor.code ?? null,
      status: valor.status ?? null
    }
  }

  if (Array.isArray(valor)) {
    return valor
      .slice(0, 20)
      .map(item =>
        resumirValorSeguro(
          item,
          profundidade + 1,
          vistos
        )
      )
  }

  const resultado = {}

  for (const chave of Object.keys(valor).slice(0, 30)) {
    if (camposSensíveis.test(chave)) {
      resultado[chave] = '[REDACTED]'
      continue
    }

    try {
      resultado[chave] = resumirValorSeguro(
        valor[chave],
        profundidade + 1,
        vistos,
        chave
      )
    } catch {
      resultado[chave] = '[Não foi possível ler o campo]'
    }
  }

  return resultado
}

function resumirRetornoBaileys(retorno) {
  if (!Array.isArray(retorno)) {
    return {
      formato_retorno: typeof retorno,
      retorno_valido: false,
      detalhes: resumirValorSeguro(retorno)
    }
  }

  return {
    formato_retorno: 'array',
    retorno_valido: true,
    detalhes: retorno.map(item => ({
      jid: mascararIdentificador(item?.jid),
      status: item?.status ?? null,
      content: resumirValorSeguro(item?.content)
    }))
  }
}

// Para uma inclusão individual, exige exatamente um item de retorno.
// Somente status 200, sem indicação de erro, é aceito como sucesso inicial.
// A confirmação definitiva depende da consulta posterior dos participantes.
function identificarResultadoBaileys(retorno) {
  if (!Array.isArray(retorno) || retorno.length !== 1) {
    return {
      confirmado: false,
      motivo: 'Baileys não retornou exatamente um resultado para o participante solicitado.'
    }
  }

  const item = retorno[0]

  if (!item || typeof item !== 'object') {
    return {
      confirmado: false,
      motivo: 'Baileys retornou um resultado em formato inválido.'
    }
  }

  const status = Number(item.status)

  const erroInformado =
    item.content?.attrs?.error ??
    item.content?.attrs?.code ??
    null

  if (status !== 200 || erroInformado !== null) {
    return {
      confirmado: false,
      motivo: `WhatsApp não confirmou a inclusão. Status: ${item.status ?? 'indefinido'}.`
    }
  }

  return {
    confirmado: true,
    motivo: 'Baileys retornou um único status 200 sem indicação de erro. Aguardando confirmação pela consulta dos participantes.'
  }
}

if (!['SIMULACAO', 'INTEGRACAO', 'PRODUCAO'].includes(mode)) {
  sair('WORKER_INCLUSAO_MODE deve ser SIMULACAO, INTEGRACAO ou PRODUCAO.')
}

if (!Number.isInteger(limit) || limit !== 1) {
  sair('WORKER_INCLUSAO_LIMIT deve ser exatamente 1.')
}

if (
  !/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(operacaoId)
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

  if (env.WA_DEDICADO_CONFIRMADO !== 'SIM') {
    sair('Produção bloqueada. Confirme que a sessão pertence a um número WhatsApp dedicado.')
  }

  if (!authDir || !isAbsolute(authDir) || authDir === './auth_info_baileys') {
    sair('Produção bloqueada. WA_AUTH_DIR deve apontar para uma pasta absoluta de sessão dedicada.')
  }
}

if (mode === 'INTEGRACAO' && env.WORKER_INTEGRACAO_CONFIRMA_TURMA_TESTE !== 'SIM') {
  sair('Modo INTEGRACAO exige confirmar o uso exclusivo de dados de teste.')
}

const supabaseUrl = env.SUPABASE_URL
const supabaseKey = env.SUPABASE_SECRET_KEY

if (!supabaseUrl || !supabaseKey) {
  sair('Configure SUPABASE_URL e SUPABASE_SECRET_KEY no .env.')
}

const supabase = createClient(supabaseUrl, supabaseKey, {
  auth: {
    persistSession: false,
    autoRefreshToken: false
  }
})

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

  const { data: grupo, error: erroGrupo } = await supabase
    .from('grupos_whatsapp')
    .select('id, whatsapp_group_id, ativo, autorizado, disponivel_no_whatsapp, modo_operacao')
    .eq('id', op.grupo_id)
    .maybeSingle()

  if (erroGrupo) throw erroGrupo
  if (
    !grupo ||
    (op.grupo_jid && grupo.whatsapp_group_id !== op.grupo_jid) ||
    !grupo.ativo ||
    !grupo.autorizado ||
    grupo.disponivel_no_whatsapp !== true ||
    grupo.modo_operacao !== 'operacao_controlada' ||
    !grupo.whatsapp_group_id?.endsWith('@g.us')
  ) {
    return { valido: false, motivo: 'Grupo não está autorizado para operação neste momento.' }
  }

  const { data: aluno, error: erroAluno } = await supabase
    .from('alunos')
    .select('id, telefone')
    .eq('id', op.aluno_id)
    .maybeSingle()

  if (erroAluno) throw erroAluno
  if (!aluno?.telefone) {
    return { valido: false, motivo: 'Aluno não encontrado ou sem telefone cadastrado.' }
  }

  const telefone = normalizarTelefone(aluno.telefone)
  if (!telefone) return { valido: false, motivo: 'Telefone do aluno inválido.' }
  if (op.aluno_telefone && normalizarTelefone(op.aluno_telefone) !== telefone) {
    return { valido: false, motivo: 'O telefone do aluno foi alterado após a criação da operação.' }
  }

  let duracaoContratada = null

  if (op.tipo_concessao === 'primeira_concessao') {
    if (!op.pagamento_id || !op.matricula_id || op.periodo_origem_id) {
      return { valido: false, motivo: 'Primeira concessão exige pagamento e matrícula, sem período de origem.' }
    }

    const { data: pagamento, error: erroPagamento } = await supabase
      .from('pagamentos')
      .select('id, aluno_id, produto_id, matricula_id, status, duracao_dias_contratada')
      .eq('id', op.pagamento_id)
      .maybeSingle()
    if (erroPagamento) throw erroPagamento

    const { data: matricula, error: erroMatricula } = await supabase
      .from('matriculas')
      .select('id, aluno_id, turma_id, produto_id, status')
      .eq('id', op.matricula_id)
      .maybeSingle()
    if (erroMatricula) throw erroMatricula

    if (
      !pagamento || pagamento.aluno_id !== op.aluno_id ||
      pagamento.matricula_id !== op.matricula_id || pagamento.status !== 'aprovado' ||
      !matricula || matricula.aluno_id !== op.aluno_id ||
      matricula.status !== 'ativa' || !matricula.turma_id
    ) {
      return { valido: false, motivo: 'Pagamento ou matrícula não corresponde aos requisitos da primeira concessão.' }
    }

    const { data: vinculo, error: erroVinculo } = await supabase
      .from('turmas_grupos_whatsapp')
      .select('turma_id')
      .eq('turma_id', matricula.turma_id)
      .eq('grupo_whatsapp_id', op.grupo_id)
      .eq('ativo', true)
      .maybeSingle()
    if (erroVinculo) throw erroVinculo
    if (!vinculo) return { valido: false, motivo: 'Grupo não está relacionado ativamente à turma da matrícula.' }

    duracaoContratada = pagamento.duracao_dias_contratada
    if (!Number.isInteger(duracaoContratada) || duracaoContratada <= 0) {
      const produtoId = pagamento.produto_id || matricula.produto_id
      if (!produtoId) return { valido: false, motivo: 'Produto não encontrado para determinar a duração contratada.' }
      const { data: produto, error: erroProduto } = await supabase
        .from('produtos').select('duracao_dias').eq('id', produtoId).maybeSingle()
      if (erroProduto) throw erroProduto
      duracaoContratada = produto?.duracao_dias
    }
  }

  if (op.tipo_concessao === 'renovacao') {
    if (!op.pagamento_id || op.matricula_id || op.periodo_origem_id) {
      return { valido: false, motivo: 'Renovação exige pagamento sem matrícula e sem período de origem.' }
    }

    const { data: pagamento, error: erroPagamento } = await supabase
      .from('pagamentos')
      .select('id, aluno_id, produto_id, grupo_id, matricula_id, status, duracao_dias_contratada')
      .eq('id', op.pagamento_id)
      .maybeSingle()
    if (erroPagamento) throw erroPagamento
    if (
      !pagamento || pagamento.aluno_id !== op.aluno_id ||
      (pagamento.grupo_id && pagamento.grupo_id !== op.grupo_id) ||
      pagamento.matricula_id !== null || pagamento.status !== 'aprovado' ||
      !pagamento.produto_id
    ) {
      return { valido: false, motivo: 'Pagamento da renovação inválido ou não aprovado.' }
    }

    const { data: produto, error: erroProduto } = await supabase
      .from('produtos').select('id, tipo, duracao_dias').eq('id', pagamento.produto_id).maybeSingle()
    if (erroProduto) throw erroProduto
    if (!produto || produto.tipo !== 'periodo_acesso') {
      return { valido: false, motivo: 'Produto da renovação não é do tipo periodo_acesso.' }
    }

    duracaoContratada = pagamento.duracao_dias_contratada
    if (!Number.isInteger(duracaoContratada) || duracaoContratada <= 0) {
      duracaoContratada = produto.duracao_dias
    }

    if (!op.periodo_base_id) {
      return { valido: false, motivo: 'Renovação sem período-base explícito retornado pela RPC.' }
    }

    const { data: periodoBase, error: erroPeriodoBase } = await supabase
      .from('periodos_acesso')
      .select('id, termina_em, status')
      .eq('id', op.periodo_base_id)
      .eq('aluno_id', op.aluno_id)
      .eq('grupo_id', op.grupo_id)
      .maybeSingle()
    if (erroPeriodoBase) throw erroPeriodoBase

    if (
      !periodoBase ||
      !['ativo', 'agendado'].includes(periodoBase.status) ||
      new Date(periodoBase.termina_em).getTime() <= Date.now()
    ) {
      return { valido: false, motivo: 'O período-base da renovação não está mais vigente; reconcilie a operação.' }
    }
  }

  if (op.tipo_concessao === 'reinsercao') {
    if (op.pagamento_id || op.matricula_id || !op.periodo_origem_id) {
      return { valido: false, motivo: 'Reinserção exige período original e não admite pagamento ou matrícula.' }
    }

    const { data: periodo, error: erroPeriodo } = await supabase
      .from('periodos_acesso')
      .select('id, aluno_id, grupo_id, termina_em, status')
      .eq('id', op.periodo_origem_id)
      .eq('aluno_id', op.aluno_id)
      .eq('grupo_id', op.grupo_id)
      .maybeSingle()
    if (erroPeriodo) throw erroPeriodo
    if (
      !periodo || !['ativo', 'agendado'].includes(periodo.status) ||
      new Date(periodo.termina_em).getTime() <= Date.now()
    ) {
      return { valido: false, motivo: 'Período original não pertence ao aluno/grupo ou não está vigente.' }
    }
  }

  if (
    op.tipo_concessao !== 'reinsercao' &&
    (!Number.isInteger(duracaoContratada) || duracaoContratada <= 0)
  ) {
    return { valido: false, motivo: 'Não foi possível determinar uma duração contratada positiva.' }
  }

  return {
    valido: true,
    tipoConcessao: op.tipo_concessao,
    duracaoContratada,
    telefone,
    jid: criarJidTelefone(telefone),
    grupoJid: grupo.whatsapp_group_id
  }
}
async function buscarOperacaoParaSimulacao() {
  const { data: op, error } = await supabase
    .from('operacoes_grupo_whatsapp')
    .select(`
      id,
      pagamento_id,
      matricula_id,
      aluno_id,
      grupo_id,
      acao,
      status,
      tipo_concessao,
      periodo_origem_id,
      periodo_base_id,
      tentativas,
      agendada_para
    `)
    .eq('id', operacaoId)
    .maybeSingle()

  if (error) throw error

  if (!op) {
    console.log('Operação não encontrada.')
    return null
  }

  return {
    ...op,
    operacao_id: op.id
  }
}

async function simular() {
  console.log('WORKER DE INCLUSÃO - MODO SIMULAÇÃO')
  console.log('Nenhuma conexão WhatsApp será iniciada.')
  console.log('Nenhuma operação será reivindicada ou alterada.')
  console.log(`Operação consultada: ${operacaoId}`)

  const op = await buscarOperacaoParaSimulacao()

  if (!op) return

  console.log(`Ação: ${op.acao}`)
  console.log(`Status: ${op.status}`)
  console.log(`Aluno: ${op.aluno_id}`)
  console.log(`Grupo: ${op.grupo_id}`)
  console.log(`Pagamento: ${op.pagamento_id}`)
  console.log(`Matrícula: ${op.matricula_id}`)
  console.log(`Tipo de concessão: ${op.tipo_concessao}`)
  console.log(`Período de origem: ${op.periodo_origem_id}`)
  console.log(`Tentativas: ${op.tentativas}`)

  if (op.acao !== 'adicionar') {
    console.log('Operação ignorada: não é uma inclusão.')
    return
  }

  if (!['pendente', 'falha'].includes(op.status)) {
    console.log('Operação não está disponível para reivindicação.')
    return
  }

  const validacao = await validarBancoAntesDaInclusao(op)

  if (!validacao.valido) {
    console.log(`Validação bloqueada: ${validacao.motivo}`)
    return
  }

  if (op.tipo_concessao === 'reinsercao') {
    console.log('Período original validado; a reinserção não exige pagamento ou matrícula.')
  } else if (op.tipo_concessao === 'renovacao') {
    console.log('Pagamento de renovação aprovado e período-base validado.')
  } else {
    console.log('Pagamento aprovado, matrícula ativa e vínculo com a turma validados.')
  }
  console.log('Grupo autorizado para operação controlada.')
  console.log(`Telefone validado: ${mascararIdentificador(validacao.telefone)}`)
  console.log(`JID do grupo: ${validacao.grupoJid}`)
  console.log('Operação elegível para um teste controlado.')
  console.log('\nSimulação concluída. Nenhum dado foi alterado.')
}

async function processarOperacao(op) {
  let chamadaExternaIniciada = false
  let evidenciaExternaConcluida = false
  let retornoBaileys = null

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

    const validacao = await validarBancoAntesDaInclusao(op)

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

    if (
      estado.statusIdentificacao === 'inequivoca' &&
      estado.encontrados.length === 1 &&
      estado.alvoAindaPresente
    ) {
      evidenciaExternaConcluida = true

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
        `Aluno já estava no grupo. Supabase atualizado: ${rotulo}`
      )

      console.log(
        `Período de acesso: ${confirmacao.inicio_em} até ${confirmacao.termina_em}`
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

    retornoBaileys = await adapter.adicionarParticipante(
      validacao.grupoJid,
      participanteJid,
      {
        onMutationStart: async () => {
          const autorizado = await rpc('iniciar_chamada_externa_grupo_whatsapp', {
            p_operacao_id: op.operacao_id,
            p_worker_id: workerId,
            p_lease_token: op.lease_token
          })
          if (autorizado !== true) {
            throw new Error('Lease invalido ou expirado: chamada externa bloqueada.')
          }
          chamadaExternaIniciada = true
        }
      }
    )

    const diagnosticoBaileys = identificarResultadoBaileys(retornoBaileys)
    const resumoBaileys = resumirRetornoBaileys(retornoBaileys)

    console.log('Retorno da inclusão pelo Baileys:')
    console.log(JSON.stringify(resumoBaileys, null, 2))

    if (!diagnosticoBaileys.confirmado) {
      throw new Error(diagnosticoBaileys.motivo)
    }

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

    console.log(`Inclusão confirmada pelo WhatsApp e Supabase: ${rotulo}`)

    console.log(
      `Período de acesso: ${confirmacao.inicio_em} até ${confirmacao.termina_em}`
    )
  } catch (erro) {
    console.error(`Erro na operação ${rotulo}:`, erro.message)

    try {
      if (chamadaExternaIniciada || evidenciaExternaConcluida) {
        await finalizarOperacao(
          op,
          'indeterminada',
          `A chamada externa foi iniciada, mas o resultado não pôde ser confirmado: ${erro.message}`,
          {
            exige_reconciliacao: true,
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
          `Falha antes da chamada ao WhatsApp: ${erro.message}`,
          { chamada_externa_iniciada: false },
          300
        )
      }
    } catch (erroFinalizacao) {
      console.error(
        'CRÍTICO: não foi possível registrar o resultado no Supabase:',
        erroFinalizacao.message
      )
    }
  }
}

async function cicloUnico() {
  if (!wa.isOpen()) {
    throw new Error('WhatsApp não está conectado.')
  }

  console.log(`Reivindicando exclusivamente a operação: ${operacaoId}`)

  const operacoes = await rpc(
    'reivindicar_inclusao_especifica_grupo_whatsapp',
    {
      p_worker_id: workerId,
      p_operacao_id: operacaoId,
      p_lease_segundos: 240
    }
  )

  if (!operacoes?.length) {
    console.log('A operação específica não está elegível para processamento.')
    console.log('Nenhuma outra operação será reivindicada.')
    return
  }

  if (operacoes.length !== 1) {
    throw new Error('A RPC retornou uma quantidade inesperada de operações.')
  }

  const op = operacoes[0]

  if (op.operacao_id !== operacaoId) {
    throw new Error('A operação retornada não corresponde ao ID autorizado.')
  }

  await processarOperacao(op)
}

function encerrar() {
  if (encerrando) return

  encerrando = true
  console.log('\nEncerramento solicitado.')
}

process.on('SIGINT', encerrar)
process.on('SIGTERM', encerrar)

async function main() {
  console.log(`WORKER DE INCLUSÃO - MODO ${mode}`)
  console.log(`Identificador: ${workerId}`)

  if (mode === 'SIMULACAO') {
    await simular()
    return
  }

  console.log(`Operação autorizada: ${operacaoId}`)
  console.log('Modo de execução: ciclo único.')
  console.log('Limite: uma operação.')

  if (mode === 'INTEGRACAO') {
    const { createSimulatedGroupAdapter } = await import('./adaptadorParticipantesSimulado.js')
    const iniciais = (env.WORKER_INTEGRACAO_PARTICIPANTES_INICIAIS || '')
      .split(',').map(item => item.trim()).filter(Boolean)
    adapter = createSimulatedGroupAdapter({ initialParticipants: iniciais })
    wa = { isOpen: () => true, stop() {} }
    console.log('INTEGRACAO: Supabase real; WhatsApp simulado.')
    await cicloUnico()
    return
  }

  const [{ createWhatsApp }, { createBaileysGroupAdapter }] = await Promise.all([
    import('./whatsapp.js'),
    import('./baileysGrupos.js')
  ])
  wa = createWhatsApp({
    onLoggedOut: () => {
      console.error('Sessão encerrada. Reautentique o WhatsApp.')
      process.exit(1)
    }
  })
  adapter = createBaileysGroupAdapter(wa)
  try {
    wa.start()
    await wa.waitOpen(120000)
    await cicloUnico()
  } finally {
    wa.stop()
    console.log('Ciclo único encerrado. Worker finalizado.')
  }
}

main()
  .catch(erro => {
    console.error('Erro fatal no worker de inclusão:', erro)
    process.exitCode = 1
  })
  .finally(() => {
    if (wa) wa.stop()
  })
