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
 * Contrato do repositorio:
 * - buscarGrupoDaTurma(turmaId)
 * - reservarCriacao({ turmaId, nomeGrupo })
 * - confirmarCriacao({ turmaId, nomeGrupo, grupoJid, operacaoId })
 * - marcarFalha({ operacaoId, motivo })
 * - marcarIndeterminada({ operacaoId, motivo, grupoJid? })
 *
 * A reserva deve ser atômica no banco. O repositório de produção deverá
 * implementá-la por RPC, impedindo duas criações concorrentes para a turma.
 */
export async function executarCriacaoGrupo({
  turmaId,
  nomeGrupo,
  primeiroParticipanteJid,
  adapter,
  repositorio
}) {
  const turma = validarTexto(turmaId, 'Turma')
  const nome = validarTexto(nomeGrupo, 'Nome do grupo')
  const participanteJid = validarJidParticipante(primeiroParticipanteJid)

  if (!adapter || typeof adapter.criarGrupo !== 'function' ||
      typeof adapter.consultarGrupo !== 'function') {
    throw new Error('Adaptador de criação de grupos inválido.')
  }

  if (!repositorio ||
      typeof repositorio.buscarGrupoDaTurma !== 'function' ||
      typeof repositorio.reservarCriacao !== 'function' ||
      typeof repositorio.confirmarCriacao !== 'function' ||
      typeof repositorio.marcarFalha !== 'function' ||
      typeof repositorio.marcarIndeterminada !== 'function' ||\n      typeof repositorio.validarPrimeiroParticipante !== 'function' ||\n      typeof repositorio.marcarInicio !== 'function' ||\n      typeof repositorio.registrarGrupoCriado !== 'function') {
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
    nomeGrupo: nome
  })

  if (!reserva?.adquirida || !reserva.operacaoId) {
    return {
      status: 'reserva_indisponivel',
      criado: false
    }
  }

  let chamadaExternaIniciada = false
  let grupoJid = null

  try {
    // Revalida o primeiro aluno imediatamente antes da mutacao externa.
    const elegibilidade = await repositorio.validarPrimeiroParticipante({
      turmaId: turma,
      operacaoId: reserva.operacaoId,
      primeiroParticipanteJid: participanteJid
    })

    if (elegibilidade !== true) {
      throw new Error('O primeiro aluno nao possui mais elegibilidade para entrar no grupo.')
    }

    const inicioRegistrado = await repositorio.marcarInicio({\n      operacaoId: reserva.operacaoId,\n      leaseToken: reserva.leaseToken\n    })\n\n    if (inicioRegistrado !== true) {\n      throw new Error('O banco nao autorizou o inicio da chamada externa.')\n    }\n\n    chamadaExternaIniciada = true\n\n    const criacao = await adapter.criarGrupo(
      nome,
      [participanteJid],
      {
        onMutationStart: () => {
          chamadaExternaIniciada = true
        }
      }
    )

    grupoJid = validarJidGrupo(criacao?.id)

    const metadata = await adapter.consultarGrupo(grupoJid)

    if (metadata?.id !== grupoJid) {
      throw new Error('A consulta posterior retornou outro grupo.')
    }

    if (metadata.subject !== nome) {
      throw new Error('O nome do grupo não corresponde ao solicitado.')
    }

    validarPresencaInicial(metadata, participanteJid)

    const confirmado = await repositorio.confirmarCriacao({
      turmaId: turma,
      nomeGrupo: nome,
      grupoJid,
      operacaoId: reserva.operacaoId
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
      await repositorio.marcarIndeterminada({
        operacaoId: reserva.operacaoId,
        motivo,
        ...(grupoJid ? { grupoJid } : {})
      })

      return {
        status: 'indeterminada',
        grupoJid,
        criado: Boolean(grupoJid),
        motivo
      }
    }

    await repositorio.marcarFalha({
      operacaoId: reserva.operacaoId,
      motivo
    })

    return {
      status: 'falha',
      criado: false,
      motivo
    }
  }
}
