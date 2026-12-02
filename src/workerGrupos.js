
import { randomUUID } from 'node:crypto'
import { simularMutacaoGrupo } from './simulacaoMutacaoGrupo.js'
import { isAbsolute } from 'node:path'
import { createBaileysGroupAdapter } from './baileysGrupos.js'
import { hashPnMutacao, transicionarMutacao } from './mutacaoWhatsApp.js'
import { pathToFileURL } from 'node:url'
import { executarMutacaoIntegracao } from './workersIntegracao.js'
import { executarWorkerIntegracaoCli } from './workerIntegracaoCli.js'
export const executarRemocaoIntegracao = (opcoes, carregarCliente) => executarMutacaoIntegracao('remocao',opcoes,carregarCliente)

const entradaDireta = Boolean(process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href)

const env = process.env

const mode = (env.WORKER_GRUPOS_MODE || 'SIMULACAO')
  .trim()
  .toUpperCase()

const limit = Number.parseInt(env.WORKER_GRUPOS_LIMIT || '1', 10)

const operacaoId = (env.WORKER_GRUPOS_OPERACAO_ID || '').trim()

const workerId = randomUUID()

function sair(mensagem) {
  console.error(mensagem)
  process.exit(1)
}

if (entradaDireta) {
  if (!['SIMULACAO', 'INTEGRACAO', 'PRODUCAO'].includes(mode)) {
    sair('WORKER_GRUPOS_MODE deve ser SIMULACAO, INTEGRACAO ou PRODUCAO.')
  }

  if (!Number.isInteger(limit) || limit !== 1) {
    sair('WORKER_GRUPOS_LIMIT deve ser exatamente 1.')
  }

  if (
    mode === 'PRODUCAO' &&
    !/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(operacaoId)
  ) {
    sair('Informe um WORKER_GRUPOS_OPERACAO_ID válido para produção.')
  }

  if (
    mode === 'PRODUCAO' &&
    (
      env.WORKER_GRUPOS_CONFIRMA_REMOCAO !== 'SIM' ||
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

async function confirmarRemocao(op, resultado) {
  const data = await rpc('confirmar_remocao_grupo_whatsapp', {
    p_operacao_id: op.operacao_id,
    p_worker_id: workerId,
    p_lease_token: op.lease_token,
    p_id_externo: null,
    p_resultado: resultado
  })

  if (data !== true) {
    throw new Error('O Supabase não confirmou a remoção.')
  }
}

async function validarBancoAntesDaRemocao(op) {
  const { data: grupo, error: erroGrupo } = await supabase
    .from('grupos_whatsapp')
    .select(`
      id,
      whatsapp_group_id,
      ativo,
      autorizado,
      disponivel_no_whatsapp,
      modo_operacao
    `)
    .eq('id', op.grupo_id)
    .maybeSingle()

  if (erroGrupo) throw erroGrupo

  if (
    !grupo ||
    grupo.whatsapp_group_id !== op.grupo_jid ||
    !/^\d+(?:-\d+)?@g\.us$/.test(grupo.whatsapp_group_id) ||
    !grupo.ativo ||
    !grupo.autorizado ||
    grupo.disponivel_no_whatsapp !== true ||
    grupo.modo_operacao !== 'operacao_controlada'
  ) {
    return {
      valido: false,
      motivo: 'Grupo não está autorizado para operação neste momento.'
    }
  }

  const { data: participacao, error: erroParticipacao } = await supabase
    .from('participacoes_grupo')
    .select('id, status, created_at')
    .eq('aluno_id', op.aluno_id)
    .eq('grupo_id', op.grupo_id)
    .order('created_at', { ascending: false })
    .order('id', { ascending: false })
    .limit(1)
    .maybeSingle()

  if (erroParticipacao) throw erroParticipacao

  if (!participacao || participacao.status !== 'remocao_pendente') {
    return {
      valido: false,
      motivo: 'Participação não está mais aguardando remoção.'
    }
  }

  const { data: acessos, error: erroAcessos } = await supabase
    .from('periodos_acesso')
    .select('id')
    .eq('aluno_id', op.aluno_id)
    .eq('grupo_id', op.grupo_id)
    .in('status', ['ativo', 'agendado'])
    .gt('termina_em', new Date().toISOString())
    .limit(1)

  if (erroAcessos) throw erroAcessos

  if (acessos?.length) {
    return {
      valido: false,
      motivo: 'O aluno possui acesso vigente. Remoção bloqueada.'
    }
  }

  // Uma nova concessão pendente, em execução ou indeterminada bloqueia
  // a remoção até que a inclusão seja concluída ou reconciliada.
  const { data: concessoes, error: erroConcessoes } = await supabase
    .from('operacoes_grupo_whatsapp')
    .select('id, status, tipo_concessao')
    .eq('aluno_id', op.aluno_id)
    .eq('grupo_id', op.grupo_id)
    .eq('acao', 'adicionar')
    .in('status', ['pendente', 'processando', 'falha', 'indeterminada'])
    .limit(1)

  if (erroConcessoes) throw erroConcessoes

  if (concessoes?.length) {
    return {
      valido: false,
      motivo: 'Existe uma concessão nova pendente, em processamento ou indeterminada. Remoção bloqueada até a reconciliação.'
    }
  }

  return { valido: true }
}

async function processarOperacao(op) {
  let chamadaExternaIniciada = false
  let evidenciaExternaConcluida = false
  let observacaoPosMutacao

  const rotulo = `${op.operacao_id} | aluno ${op.aluno_id} | grupo ${op.grupo_id}`

  console.log(`\nAnalisando remoção: ${rotulo}`)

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

    const validacao = await validarBancoAntesDaRemocao(op)

    if (!validacao.valido) {
      await finalizarOperacao(
        op,
        'falha',
        validacao.motivo,
        { bloqueada_antes_do_whatsapp: true },
        86400
      )

      console.log(`Remoção bloqueada: ${validacao.motivo}`)
      return
    }

    const estado = await adapter.consultarGrupo(
      op.grupo_jid,
      op.aluno_telefone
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

      console.log('Remoção bloqueada: identificação ambígua.')
      return
    }

    if (
      estado.statusIdentificacao === 'ausente' && estado.listaComparavelNoModo &&
      estado.encontrados.length === 0
    ) {
      evidenciaExternaConcluida = true

      await confirmarRemocao(op, {
        consulta_conclusiva: true,
        consulta_whatsapp_confirmada: true,
        membro_ausente_confirmado: true,
        ausente_antes_da_remocao: true,
        participantes_sem_telefone: estado.participantesSemTelefone
      })

      console.log(`Participante já estava ausente. Banco atualizado: ${rotulo}`)
      return
    }

    if (
      estado.statusIdentificacao !== 'inequivoca' ||
      !estado.alvoAindaPresente
    ) {
      await finalizarOperacao(
        op,
        'falha',
        'A correspondência encontrada não foi confirmada como participante presente.',
        { presenca_nao_confirmada: true },
        86400
      )

      console.log('Remoção bloqueada: presença do participante não confirmada.')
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

      console.log('Remoção bloqueada: bot não é administrador.')
      return
    }

    const participanteId = estado.participanteJid

    if (
      typeof participanteId !== 'string' ||
      !participanteId.endsWith('@s.whatsapp.net')
    ) {
      await finalizarOperacao(
        op,
        'falha',
        'Participante sem JID telefônico válido. Remoção bloqueada.',
        { identificador_telefonico_indisponivel: true },
        86400
      )

      console.log('Remoção bloqueada: JID telefônico indisponível.')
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

    if (!await transicionarMutacao(rpc, op, workerId, 'autorizar', participanteId)) {
      throw new Error('Remocao sem autorizacao operacional.')
    }

    await adapter.removerParticipante(
      op.grupo_jid,
      participanteId,
      {
        onMutationStart: async () => {
          if (encerrando) throw new Error('Encerramento antes do marcador.')
          chamadaExternaIniciada = true
          if (!await transicionarMutacao(rpc, op, workerId, 'iniciar', participanteId)) {
            chamadaExternaIniciada = false
            throw new Error('Marcador de remocao rejeitado.')
          }
          if (!(Date.parse(op.lease_expires_at) > Date.now())) throw new Error('Lease expirou apos o marcador.')
        }
      }
    )

    if (chamadaExternaIniciada && !await transicionarMutacao(rpc, op, workerId, 'retorno')) {
      throw new Error('Nao foi possivel registrar o retorno da remocao.')
    }

    const verificacao = await adapter.consultarGrupo(
      op.grupo_jid,
      op.aluno_telefone,
      participanteId
    )

    if (chamadaExternaIniciada) {
      const presente = verificacao.statusIdentificacao === 'inequivoca' &&
        verificacao.encontrados.length === 1 && verificacao.alvoConfirmadoNoModo
      const ausente = verificacao.statusIdentificacao === 'ausente' &&
        verificacao.encontrados.length === 0 && verificacao.listaComparavelNoModo
      if (presente || ausente) {
        observacaoPosMutacao = {
          operacao_id: op.operacao_id, aluno_id: op.aluno_id, grupo_jid: op.grupo_jid,
          consultado_em: new Date().toISOString(), consulta_conclusiva: true,
          membro_encontrado: presente, presenca: presente ? 'presente' : 'ausente',
          motivo: presente ? 'identificador_confirmado_no_modo_do_grupo' : 'sem_correspondencia_na_lista_comparavel',
          pn_sha256: hashPnMutacao(participanteId)
        }
      }
    }

    if (
      verificacao.encontrados.length > 0 ||
      verificacao.alvoAindaPresente ||
      verificacao.statusIdentificacao !== 'ausente' || !verificacao.listaComparavelNoModo ||
      verificacao.identificacaoAmbigua ||
      verificacao.conflitoIdentificacao
    ) {
      throw new Error(
        'A consulta posterior não comprovou a ausência segura do participante.'
      )
    }

    evidenciaExternaConcluida = true

    await confirmarRemocao(op, {
      consulta_conclusiva: true,
      consulta_whatsapp_confirmada: true,
      membro_ausente_confirmado: true,
      consulta_posterior_confirmada: true,
      bot_administrador: true,
      participantes_sem_telefone: verificacao.participantesSemTelefone,
      quantidade_participantes_apos_remocao: verificacao.quantidade
    })

    console.log(`Remoção confirmada pelo WhatsApp e Supabase: ${rotulo}`)
  } catch (erro) {
    console.error(`Erro na operação ${rotulo}: falha no processamento.`)

    try {
      if (chamadaExternaIniciada || evidenciaExternaConcluida) {
        await finalizarOperacao(
          op,
          'indeterminada',
          `A chamada externa foi iniciada, mas o resultado não pôde ser confirmado: falha operacional`,
          { exige_reconciliacao: true }
        ).catch(erroFinalizacao => {
          // Um retorno tardio v?lido pode j? ter sido registrado ap?s o sweep.
          if (!observacaoPosMutacao) throw erroFinalizacao
        })

        if (observacaoPosMutacao) {
          const resultado = await rpc('reconciliar_remocao_grupo_whatsapp', {
            p_operacao_id: op.operacao_id,
            p_membro_encontrado: observacaoPosMutacao.membro_encontrado,
            p_resultado_consulta: observacaoPosMutacao
          })
          if (['concluida', 'cancelada'].includes(resultado)) {
            console.log('Remocao reconciliada apos consulta conclusiva.')
            return
          }
        }
        console.error('Resultado indeterminado. Não haverá nova tentativa automática.')
      } else {
        await finalizarOperacao(
          op,
          'falha',
          `Falha antes da chamada ao WhatsApp: falha operacional`,
          { chamada_externa_iniciada: false },
          300
        )
      }
    } catch (erroFinalizacao) {
      console.error(
        'CRÍTICO: não foi possível registrar o resultado no Supabase:',
        'Falha no registro operacional.'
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
    'reivindicar_remocao_especifica_grupo_whatsapp',
    {
      p_worker_id: workerId,
      p_operacao_id: operacaoId,
      p_lease_segundos: 180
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

if (entradaDireta && mode!=='INTEGRACAO') {
  process.on('SIGINT', encerrar)
  process.on('SIGTERM', encerrar)
}

async function main() {
  if (mode==='INTEGRACAO') {
    await executarWorkerIntegracaoCli(executarRemocaoIntegracao,env,{operacaoId:operacaoId.toLowerCase()})
    return
  }
  console.log(`WORKER DE GRUPOS - MODO ${mode}`)
  console.log(`Identificador: ${workerId}`)

  if (mode === 'SIMULACAO') {
    simularMutacaoGrupo('remover')
    return
  }

  console.log(`Operação autorizada: ${operacaoId}`)
  console.log('Modo de execução: ciclo único.')
  console.log('Limite: uma operação.')

  const supabaseUrl = env.SUPABASE_URL
  const supabaseKey = env.SUPABASE_SECRET_KEY

  if (!supabaseUrl || !supabaseKey) {
    sair('Configure SUPABASE_URL e SUPABASE_SECRET_KEY no .env.')
  }

  const { createClient } = await import('@supabase/supabase-js')
  const { createWhatsApp } = await import('./whatsapp.js')

  supabase = createClient(supabaseUrl, supabaseKey, {
    auth: {
      persistSession: false,
      autoRefreshToken: false
    }
  })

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

    console.log('WhatsApp conectado.')

    await cicloUnico()
  } finally {
    await wa.stop()
    console.log('Ciclo único encerrado. Worker finalizado.')
  }
}

if (entradaDireta) {
  main()
    .catch(erro => {
      console.error('Erro fatal no worker de grupos. Consulte o estado operacional.')
      process.exitCode = 1
    })
    .finally(() => {
      if (wa) wa.stop()
    })
}
