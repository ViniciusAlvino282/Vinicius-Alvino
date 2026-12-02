import { normalizarTelefone } from './baileysGrupos.js'

function exigirDados(data, erro, contexto) {
  if (erro) {
    throw new Error(`${contexto}: ${erro.message || String(erro)}`)
  }
  return data
}

/**
 * Repositorio Supabase para o fluxo de criacao de grupo.
 * Deve ser instanciado no backend com a identidade operacional de criacao.
 * Nao conecta nem inicia o WhatsApp.
 */
export function createSupabaseGroupCreationRepository({ supabase, workerId }) {
  if (!supabase || typeof supabase.rpc !== 'function' || !workerId) {
    throw new Error('Supabase e identificador do worker sao obrigatorios.')
  }

  async function buscarGrupoDaTurma(turmaId) {
    return executarRpc('consultar_grupo_turma_worker', {
      p_turma_id: turmaId, p_worker_id: workerId
    }, 'Falha ao consultar grupo vinculado a turma')
  }

  async function reservarCriacao({ turmaId, maxParticipantes = 1 }) {
    const { data, error } = await supabase.rpc(
      maxParticipantes > 1 ? 'reservar_criacao_grupo_whatsapp_multipla' : 'reservar_criacao_grupo_whatsapp',
      {
        p_turma_id: turmaId,
        p_worker_id: workerId,
        p_lease_segundos: 240,
        ...(maxParticipantes > 1 && { p_max_participantes: maxParticipantes })
      }
    )

    exigirDados(data, error, 'Falha ao reservar criacao do grupo')
    const reserva = Array.isArray(data) ? data[0] : data

    if (!reserva) {
      throw new Error('A RPC de reserva nao retornou resultado.')
    }

    if (reserva.status === 'reserva_adquirida') {
      return {
        adquirida: true,
        operacaoId: reserva.operacao_id,
        leaseToken: reserva.lease_token,
        primeiroAlunoId: reserva.primeiro_aluno_id,
        ...(maxParticipantes > 1 && { participantes: reserva.participantes }),
        telefone: reserva.telefone,
        nomeGrupo: reserva.nome_grupo,
        primeiroParticipanteJid: reserva.telefone
          ? normalizarJidTelefone(reserva.telefone)
          : null
      }
    }

    if (reserva.status === 'grupo_existente') {
      return {
        adquirida: false,
        grupoExistente: { whatsapp_group_id: reserva.whatsapp_group_jid }
      }
    }

    return {
      adquirida: false,
      status: reserva.status,
      operacaoId: reserva.operacao_id ?? null
    }
  }

  async function validarPrimeiroParticipante({ operacaoId, leaseToken, primeiroParticipanteJid }) {
    const { data, error } = await supabase.rpc(
      'validar_primeiro_aluno_criacao_grupo_whatsapp',
      {
        p_operacao_id: operacaoId,
        p_worker_id: workerId,
        p_lease_token: leaseToken
      }
    )

    exigirDados(data, error, 'Falha ao revalidar primeiro aluno')
    const aluno = Array.isArray(data) ? data[0] : data

    if (!aluno || aluno.jid !== primeiroParticipanteJid) {
      return { valido: false }
    }

    return {
      valido: true,
      alunoId: aluno.aluno_id,
      telefone: aluno.telefone,
      jid: aluno.jid
    }
  }

  async function executarRpc(nome, parametros, contexto) {
    const { data, error } = await supabase.rpc(nome, parametros)
    exigirDados(data, error, contexto)
    return data
  }

  return {
    buscarGrupoDaTurma,
    reservarCriacao,
    validarPrimeiroParticipante,
    async marcarInicio({ operacaoId, leaseToken }) {
      const data = await executarRpc(
        'marcar_inicio_criacao_grupo_whatsapp',
        {
          p_operacao_id: operacaoId,
          p_worker_id: workerId,
          p_lease_token: leaseToken
        },
        'Falha ao registrar inicio da chamada externa'
      )
      return data === true
    },
    async registrarGrupoCriado({ operacaoId, leaseToken, grupoJid }) {
      const data = await executarRpc(
        'registrar_grupo_criado_whatsapp',
        {
          p_operacao_id: operacaoId,
          p_worker_id: workerId,
          p_lease_token: leaseToken,
          p_whatsapp_group_jid: grupoJid
        },
        'Falha ao registrar JID do grupo criado'
      )
      return data === true
    },
    async confirmarCriacao({ operacaoId, leaseToken, resultado, multipla = false }) {
      const data = await executarRpc(
        multipla ? 'confirmar_criacao_grupo_whatsapp_multipla' : 'confirmar_criacao_grupo_whatsapp',
        {
          p_operacao_id: operacaoId,
          p_worker_id: workerId,
          p_lease_token: leaseToken,
          p_resultado: resultado
        },
        'Falha ao confirmar criacao do grupo'
      )
      return multipla ? data : typeof data === 'string' && /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i.test(data)
    },
    async marcarFalha({ operacaoId, leaseToken, motivo }) {
      const data = await executarRpc(
        'marcar_falha_criacao_grupo_whatsapp',
        {
          p_operacao_id: operacaoId,
          p_worker_id: workerId,
          p_lease_token: leaseToken,
          p_motivo: motivo
        },
        'Falha ao registrar falha de criacao'
      )
      return data === true
    },
    async marcarIndeterminada({ operacaoId, leaseToken, motivo, grupoJid }) {
      const data = await executarRpc(
        'marcar_indeterminada_criacao_grupo_whatsapp',
        {
          p_operacao_id: operacaoId,
          p_worker_id: workerId,
          p_lease_token: leaseToken,
          p_motivo: motivo,
          p_whatsapp_group_jid: grupoJid ?? null
        },
        'Falha ao registrar criacao indeterminada'
      )
      return data === true
    }
  }
}

function normalizarJidTelefone(valor) {
  const telefone = normalizarTelefone(valor)
  return telefone ? telefone + '@s.whatsapp.net' : null
}
