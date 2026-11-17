function validarTexto(valor, campo) {
  if (typeof valor !== 'string' || !valor.trim()) {
    throw new Error(`${campo} é obrigatório.`)
  }
  return valor.trim()
}

function validarJidParticipante(valor) {
  const jid = validarTexto(valor, 'JID do primeiro participante')
  if (!/^\d+@s\.whatsapp\.net$/.test(jid)) {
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

function participanteCorresponde(participante, jidAlvo) {
  const candidatos = [
    participante?.id,
    participante?.jid,
    participante?.phoneNumber
  ].filter(valor => typeof valor === 'string')

  return candidatos.some(valor => {
    if (valor === jidAlvo) return true
    const digitos = valor.replace(/\D/g, '')
    const digitosAlvo = jidAlvo.split('@')[0]
    return digitos.length > 0 && digitos === digitosAlvo
  })
}

function validarPresencaInicial(metadata, jidAlvo) {
  if (!Array.isArray(metadata?.participants)) {
    throw new Error('A consulta do grupo não retornou participantes válidos.')
  }
  const correspondentes = metadata.participants.filter(p =>
    participanteCorresponde(p, jidAlvo)
  )
  if (correspondentes.length !== 1) {
    throw new Error(
      'A presença do primeiro participante não foi comprovada de forma inequívoca.'
    )
  }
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
  adapter,
  repositorio
}) {
  const turma = validarTexto(turmaId, 'Turma')
  const nomeSolicitado =
    typeof nomeGrupo === 'string' && nomeGrupo.trim()
      ? nomeGrupo.trim()
      : null

  if (!adapter ||
      typeof adapter.criarGrupo !== 'function' ||
      typeof adapter.consultarGrupo !== 'function' ||
      typeof adapter.validarDisponibilidade !== 'function') {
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

  const nomeFinal = validarTexto(
    reserva.nomeGrupo || nomeSolicitado,
    'Nome do grupo retornado pela reserva'
  )
  let chamadaExternaIniciada = false
  let grupoJid = null

  try {
    const participanteJid = validarJidParticipante(
      reserva.primeiroParticipanteJid || primeiroParticipanteJid
    )

    // Faz validacoes locais antes de marcar a chamada como iniciada.
    await adapter.validarDisponibilidade()

    const elegibilidade = await repositorio.validarPrimeiroParticipante({
      turmaId: turma,
      operacaoId: reserva.operacaoId,
      leaseToken: reserva.leaseToken,
      primeiroParticipanteJid: participanteJid
    })

    if (
      !elegibilidade ||
      elegibilidade.valido !== true ||
      elegibilidade.jid !== participanteJid ||
      !elegibilidade.alunoId
    ) {
      throw new Error('O primeiro aluno não possui mais elegibilidade para entrar no grupo.')
    }

    const inicioRegistrado = await repositorio.marcarInicio({
      operacaoId: reserva.operacaoId,
      leaseToken: reserva.leaseToken
    })

    if (inicioRegistrado !== true) {
      throw new Error('O banco não autorizou o início da chamada externa.')
    }

    // A partir deste ponto, falhas são tratadas como indeterminadas.
    chamadaExternaIniciada = true

    const criacao = await adapter.criarGrupo(
      nomeFinal,
      [participanteJid],
      {
        onMutationStart: () => {
          chamadaExternaIniciada = true
        }
      }
    )

    grupoJid = validarJidGrupo(criacao?.id)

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
    if (metadata.subject !== nomeFinal) {
      throw new Error('O nome do grupo não corresponde ao solicitado.')
    }

    validarPresencaInicial(metadata, participanteJid)

    const confirmado = await repositorio.confirmarCriacao({
      turmaId: turma,
      nomeGrupo: nomeFinal,
      grupoJid,
      operacaoId: reserva.operacaoId,
      leaseToken: reserva.leaseToken,
      resultado: {
        consulta_conclusiva: true,
        participante_inicial_confirmado: true,
        grupo_jid: grupoJid,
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
