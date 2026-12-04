import { LIMITE_LOTE_WHATSAPP } from './limitesGrupoWhatsApp.js'
import { normalizarJid } from './baileysGrupos.js'
import { classificarParticipantesIniciais } from './baileysCriacaoGrupo.js'

function validarTexto(valor, campo) {
  if (typeof valor !== 'string' || !valor.trim()) {
    throw new Error(`${campo} é obrigatório.`)
  }
  return valor.trim()
}

function validarJidParticipante(valor) {
  const jid = validarTexto(valor, 'JID do primeiro participante')
  if (normalizarJid(jid) !== jid || !jid.endsWith('@s.whatsapp.net')) {
    throw new Error('O primeiro participante precisa ter um JID telefônico válido.')
  }
  return jid
}

function validarJidGrupo(valor) {
  if (typeof valor !== 'string' || !/^[\w.-]+@g\.us$/.test(valor)) {
    throw new Error('O Baileys não retornou um identificador de grupo válido.')
  }
  return valor
}

/**
 * Orquestra a criação do grupo para a primeira concessão de acesso da turma.
 *
 * O repositório reserva a operação atomicamente, seleciona o primeiro aluno
 * elegível e revalida a elegibilidade antes da chamada externa.
 * Uma chamada iniciada nunca é repetida automaticamente.
 */
export async function executarCriacaoGrupo({
  turmaId,
  nomeGrupo,
  primeiroParticipanteJid,
  maxParticipantes = 1,
  adapter,
  correlacao,
  repositorio
}) {
  const turma = validarTexto(turmaId, 'Turma')
  if (!Number.isInteger(maxParticipantes) || maxParticipantes < 1 || maxParticipantes > LIMITE_LOTE_WHATSAPP) {
    throw new Error(`O lote inicial deve ter entre 1 e ${LIMITE_LOTE_WHATSAPP} participantes.`)
  }
  const multipla = maxParticipantes > 1
  const nomeSolicitado =
    typeof nomeGrupo === 'string' && nomeGrupo.trim()
      ? nomeGrupo.trim()
      : null

  if (!adapter ||
      typeof adapter.criarGrupo !== 'function' ||
      typeof adapter.consultarGrupo !== 'function' ||
      typeof adapter.validarDisponibilidade !== 'function' ||
      (multipla && typeof adapter.resolverParticipantesIniciais !== 'function')) {
    throw new Error('Adaptador de criação de grupos inválido.')
  }

  if (!repositorio ||
      typeof repositorio.buscarGrupoDaTurma !== 'function' ||
      typeof repositorio.reservarCriacao !== 'function' ||
      typeof repositorio.validarPrimeiroParticipante !== 'function' ||
      typeof repositorio.marcarInicio !== 'function' ||
      typeof repositorio.registrarGrupoCriado !== 'function' ||
      typeof repositorio.confirmarCriacao !== 'function' ||
      typeof repositorio.marcarFalha !== 'function' ||
      typeof repositorio.marcarIndeterminada !== 'function') {
    throw new Error('Repositório de criação de grupos inválido.')
  }

  const grupoAtual = await repositorio.buscarGrupoDaTurma(turma)
  if (grupoAtual?.whatsapp_group_id) {
    return {
      status: 'grupo_existente',
      grupoJid: grupoAtual.whatsapp_group_id,
      criado: false
    }
  }

  const reserva = await repositorio.reservarCriacao({
    turmaId: turma,
    ...(multipla && { maxParticipantes }),
    ...(nomeSolicitado ? { nomeGrupo: nomeSolicitado } : {})
  })

  if (reserva?.grupoExistente) {
    return {
      status: 'grupo_existente',
      grupoJid: reserva.grupoExistente.whatsapp_group_id,
      criado: false
    }
  }

  if (!reserva?.adquirida || !reserva.operacaoId) {
    return {
      status: reserva?.status || 'reserva_indisponivel',
      criado: false
    }
  }

  let chamadaExternaIniciada = false
  let grupoJid = null
  let confirmacaoIniciada = false

  try {
    const nomeFinal = validarTexto(reserva.nomeGrupo || nomeSolicitado, 'Nome do grupo reservado')
    validarTexto(reserva.leaseToken, 'Lease da reserva')
    // Faz validacoes locais antes de marcar a chamada como iniciada.
    await adapter.validarDisponibilidade()

    let elegibilidade
    let participantes
    if (multipla) {
      const lista = reserva.participantes
      if (!Array.isArray(lista) || !lista.length || lista.length > maxParticipantes ||
          lista.some(p => !p?.aluno_id || !/^[1-9][0-9]{7,14}@s\.whatsapp\.net$/.test(p?.jid)) ||
          new Set(lista.map(p => p.aluno_id)).size !== lista.length ||
          new Set(lista.map(p => p.jid)).size !== lista.length ||
          lista[0].aluno_id !== reserva.primeiroAlunoId || lista[0].jid !== reserva.primeiroParticipanteJid) {
        throw new Error('Lista de participantes reservados inválida ou duplicada.')
      }
      participantes = await adapter.resolverParticipantesIniciais(lista)
      if (!Array.isArray(participantes) || participantes.length !== lista.length ||
          participantes.some((p, i) => p?.aluno_id !== lista[i].aluno_id || p?.jid !== lista[i].jid ||
            (p.lid != null && (normalizarJid(p.lid) !== p.lid || !p.lid.endsWith('@lid'))))) {
        throw new Error('Resolucao diverge dos participantes reservados.')
      }
      const lids = participantes.map(p => p.lid).filter(Boolean)
      if (new Set(lids).size !== lids.length) {
        throw new Error('Participantes reservados resolvem para um mesmo LID.')
      }
    } else {
      const participanteJid = validarJidParticipante(
        reserva.primeiroParticipanteJid || primeiroParticipanteJid
      )
      elegibilidade = await repositorio.validarPrimeiroParticipante({
        turmaId: turma,
        operacaoId: reserva.operacaoId,
        leaseToken: reserva.leaseToken,
        primeiroParticipanteJid: participanteJid
      })
      if (!elegibilidade || elegibilidade.valido !== true ||
          elegibilidade.jid !== participanteJid || !elegibilidade.alunoId) {
        throw new Error('O primeiro aluno não possui mais elegibilidade para entrar no grupo.')
      }
      const lista = [{ aluno_id: elegibilidade.alunoId, jid: participanteJid }]
      participantes = typeof adapter.resolverParticipantesIniciais === 'function'
        ? await adapter.resolverParticipantesIniciais(lista) : lista
      if (participantes?.length !== 1 || participantes[0]?.jid !== participanteJid ||
          participantes[0].aluno_id !== elegibilidade.alunoId) throw new Error('Resolucao individual diverge da reserva.')
    }

    let nomeEnviado = nomeFinal
    let tentativa
    if (correlacao) {
      tentativa = await correlacao.preparar({ operacaoId: reserva.operacaoId, turmaId: turma,
        leaseToken: reserva.leaseToken, nome: nomeFinal })
      nomeEnviado = tentativa.nome
    }

    chamadaExternaIniciada = true
    const inicioRegistrado = await repositorio.marcarInicio({
      operacaoId: reserva.operacaoId,
      leaseToken: reserva.leaseToken
    })

    if (inicioRegistrado !== true) {
      chamadaExternaIniciada = inicioRegistrado !== false
      throw new Error('O banco não autorizou o início da chamada externa.')
    }

    // A partir deste ponto, falhas são tratadas como indeterminadas.
    chamadaExternaIniciada = true

    const criacao = await adapter.criarGrupo(
      nomeEnviado,
      participantes.map(p => p.jid),
      {
        onMutationStart: () => {
          chamadaExternaIniciada = true
        }
      }
    )

    grupoJid = validarJidGrupo(criacao?.id)

    if (correlacao) {
      try {
        await correlacao.gravar({ ...tentativa, jid: grupoJid })
      } catch {
        console.error('Falha no journal de criacao. Tentando persistir o JID no banco.')
      }
    }

    const grupoRegistrado = await repositorio.registrarGrupoCriado({
      operacaoId: reserva.operacaoId,
      leaseToken: reserva.leaseToken,
      grupoJid
    })

    if (grupoRegistrado !== true) {
      throw new Error('O banco não registrou o JID retornado pelo WhatsApp.')
    }

    const metadata = await adapter.consultarGrupo(grupoJid)

    if (metadata?.id !== grupoJid) {
      throw new Error('A consulta posterior retornou outro grupo.')
    }
    if (metadata.subject !== nomeEnviado) {
      throw new Error('O nome do grupo não corresponde ao solicitado.')
    }

    const bot = adapter.identificarAdministrador?.(metadata)
    if (!bot) throw new Error('Conta administradora ausente, ambigua ou sem permissao.')
    if (multipla) {
      const evidencias = classificarParticipantesIniciais(metadata, participantes)
      const confirmacao = {
        operacaoId: reserva.operacaoId,
        leaseToken: reserva.leaseToken,
        multipla: true,
        resultado: { grupo_jid: grupoJid, addressing_mode: metadata.addressingMode, bot, participantes: evidencias }
      }
      confirmacaoIniciada = true
      const status = await repositorio.confirmarCriacao(confirmacao).catch(() => repositorio.confirmarCriacao(confirmacao))
      if (status === 'indeterminada' || status === 'confirmado') {
        return { status, grupoJid, criado: true }
      }
      throw new Error('O banco não confirmou a criação múltipla.')
    }

    if (classificarParticipantesIniciais(metadata, participantes)[0].status !== 'presente') {
      throw new Error('A presenca do primeiro participante nao foi comprovada de forma inequivoca.')
    }

    confirmacaoIniciada = true
    const confirmado = await repositorio.confirmarCriacao({
      turmaId: turma,
      nomeGrupo: nomeFinal,
      grupoJid,
      operacaoId: reserva.operacaoId,
      leaseToken: reserva.leaseToken,
      resultado: {
        consulta_conclusiva: true,
        participante_inicial_confirmado: true,
        participante_jid_planejado: participantes[0].jid,
        addressing_mode: metadata.addressingMode,
        grupo_jid: grupoJid,
        bot,
        aluno_id: elegibilidade.alunoId,
        quantidade_participantes: metadata.participants.length
      }
    })

    if (confirmado !== true) {
      throw new Error('O banco não confirmou o vínculo do grupo com a turma.')
    }

    return {
      status: 'confirmado',
      grupoJid,
      criado: true,
      primeiroParticipanteConfirmado: true
    }
  } catch (erro) {
    const motivo = erro instanceof Error ? erro.message : String(erro)

    if (chamadaExternaIniciada) {
      if (confirmacaoIniciada && grupoJid) {
        const grupoConfirmado = await repositorio.buscarGrupoDaTurma(turma).catch(() => null)
        if (grupoConfirmado?.whatsapp_group_id === grupoJid) {
          return { status: 'confirmado', grupoJid, criado: true, ...(!multipla && { primeiroParticipanteConfirmado: true }) }
        }
      }
      const registrada = await repositorio.marcarIndeterminada({
        operacaoId: reserva.operacaoId,
        leaseToken: reserva.leaseToken,
        motivo,
        ...(grupoJid ? { grupoJid } : {})
      })

      if (registrada !== true) {
        throw new Error(
          `Resultado externo indeterminado, mas o banco não confirmou o registro: ${motivo}`
        )
      }

      return {
        status: 'indeterminada',
        grupoJid,
        criado: Boolean(grupoJid),
        motivo
      }
    }

    const registrada = await repositorio.marcarFalha({
      operacaoId: reserva.operacaoId,
      leaseToken: reserva.leaseToken,
      motivo
    })

    if (registrada !== true) {
      throw new Error(
        `Falha antes da chamada externa e o banco não confirmou a atualização: ${motivo}`
      )
    }

    return {
      status: 'falha',
      criado: false,
      motivo
    }
  }
}
