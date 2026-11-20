
function normalizarJid(valor) {
  if (typeof valor !== 'string') {
    return null
  }

  const texto = valor.trim()

  if (!texto || /\s/.test(texto)) {
    return null
  }

  const partes = texto.split('@')

  if (partes.length !== 2) {
    return null
  }

  const [usuarioOriginal, servidorOriginal] = partes

  if (!usuarioOriginal || !servidorOriginal) {
    return null
  }

  const servidor = servidorOriginal.toLowerCase()

  if (!['s.whatsapp.net', 'g.us', 'lid'].includes(servidor)) {
    return null
  }

  const usuario = usuarioOriginal.replace(/:\d+$/, '')

  if (!usuario || !/^[a-zA-Z0-9._-]+$/.test(usuario)) {
    return null
  }

  return `${usuario}@${servidor}`
}

function normalizarTelefone(valor) {
  if (typeof valor !== 'string' && typeof valor !== 'number') {
    return null
  }

  const texto = String(valor).trim()

  if (!texto || /@lid/i.test(texto)) {
    return null
  }

  let valorTelefone = texto

  if (texto.includes('@')) {
    const jid = normalizarJid(texto)

    if (!jid || !jid.endsWith('@s.whatsapp.net')) {
      return null
    }

    valorTelefone = jid.split('@')[0]
  }

  // Aceita somente números e formatação telefônica convencional.
  // Rejeita letras, asteriscos e outros caracteres suspeitos.
  if (!/^\+?[\d\s().-]+$/.test(valorTelefone)) {
    return null
  }

  const digitos = valorTelefone.replace(/\D/g, '')

  if (!digitos) {
    return null
  }

  let telefone = digitos

  if (telefone.length === 10 || telefone.length === 11) {
    telefone = `55${telefone}`
  }

  // Somente números brasileiros com DDI, DDD e número local.
  if (
    !telefone.startsWith('55') ||
    ![12, 13].includes(telefone.length)
  ) {
    return null
  }

  const ddd = Number(telefone.slice(2, 4))

  if (ddd < 11 || ddd > 99) {
    return null
  }

  return telefone
}

function telefonesEquivalentes(valor) {
  const telefone = normalizarTelefone(valor)

  if (!telefone) return []

  const formatos = new Set([telefone])

  // Brasil: 55 + DDD + número móvel com nono dígito.
  if (
    telefone.length === 13 &&
    telefone.startsWith('55') &&
    telefone[4] === '9'
  ) {
    formatos.add(
      telefone.slice(0, 4) + telefone.slice(5)
    )
  }

  // Brasil: 55 + DDD + número sem nono dígito.
  if (
    telefone.length === 12 &&
    telefone.startsWith('55')
  ) {
    formatos.add(
      telefone.slice(0, 4) + '9' + telefone.slice(4)
    )
  }

  return [...formatos]
}

function telefonesDoParticipante(participante) {
  const telefones = new Set()

  for (const campo of [
    participante.phoneNumber,
    participante.jid,
    participante.id
  ]) {
    if (typeof campo !== 'string') continue

    if (/@lid/i.test(campo)) continue

    const jid = campo.includes('@')
      ? normalizarJid(campo)
      : null

    if (
      jid &&
      !jid.endsWith('@s.whatsapp.net')
    ) {
      continue
    }

    if (
      campo.includes('@') &&
      !jid
    ) {
      continue
    }

    const telefone = normalizarTelefone(campo)

    if (telefone) {
      telefones.add(telefone)
    }
  }

  return [...telefones]
}

function telefoneDoParticipante(participante) {
  const telefones = telefonesDoParticipante(participante)

  // Não escolhe arbitrariamente números conflitantes.
  return telefones.length === 1 ? telefones[0] : null
}

function identificadoresDoParticipante(participante) {
  return [
    participante.id,
    participante.jid,
    participante.lid
  ]
    .map(normalizarJid)
    .filter(Boolean)
}

function participanteCorrespondeAIds(participante, ids) {
  const identificadores = identificadoresDoParticipante(participante)

  return identificadores.some(id => ids.has(id))
}

function telefonesSaoEquivalentes(a, b) {
  const formatosA = new Set(telefonesEquivalentes(a))

  return telefonesEquivalentes(b).some(
    formato => formatosA.has(formato)
  )
}

function possuiTelefonesConflitantes(participante) {
  const telefones = telefonesDoParticipante(participante)

  for (let i = 0; i < telefones.length; i++) {
    for (let j = i + 1; j < telefones.length; j++) {
      if (!telefonesSaoEquivalentes(telefones[i], telefones[j])) {
        return true
      }
    }
  }

  return false
}

function participantePossuiTelefoneAlvo(participante, formatosAlvo) {
  const telefones = telefonesDoParticipante(participante)

  return telefones.some(telefone =>
    telefonesEquivalentes(telefone).some(
      formato => formatosAlvo.has(formato)
    )
  )
}

export function createBaileysGroupAdapter(wa) {
  function socket() {
    if (!wa.isOpen()) {
      throw new Error('WhatsApp não está conectado.')
    }

    const sock = wa.socket()

    if (!sock) {
      throw new Error('Socket do WhatsApp indisponível.')
    }

    return sock
  }

  function validarJidGrupo(groupJid) {
    const jid = normalizarJid(groupJid)

    if (!jid || !jid.endsWith('@g.us')) {
      throw new Error('Identificador do grupo inválido.')
    }

    return jid
  }

  function criarJidTelefone(valor) {
    const telefoneNormalizado = normalizarTelefone(
      String(valor ?? '')
    )

    if (!telefoneNormalizado) {
      throw new Error('O telefone do participante não é válido.')
    }

    return `${telefoneNormalizado}@s.whatsapp.net`
  }

  function validarMetadata(metadata, groupJid) {
    if (
      !metadata ||
      normalizarJid(metadata.id) !== normalizarJid(groupJid)
    ) {
      throw new Error(
        'O grupo retornado não corresponde ao JID solicitado.'
      )
    }

    if (!Array.isArray(metadata.participants)) {
      throw new Error(
        'O WhatsApp não retornou uma lista válida de participantes.'
      )
    }
  }

  async function resolverIdentificadorParaGrupo(
    sock,
    groupJid,
    participantJid,
    metadataConhecida = null
  ) {
    const grupoNormalizado = validarJidGrupo(groupJid)
    const jidTelefone = normalizarJid(participantJid)

    if (
      !jidTelefone ||
      !jidTelefone.endsWith('@s.whatsapp.net')
    ) {
      throw new Error(
        'O identificador telefônico do participante é inválido.'
      )
    }

    const telefoneConsulta = normalizarTelefone(jidTelefone)

    if (!telefoneConsulta) {
      throw new Error(
        'Não foi possível validar o telefone do participante.'
      )
    }

    // Consulta novamente os metadados para não depender
    // de um addressingMode antigo.
    const metadata = metadataConhecida ||
      await sock.groupMetadata(grupoNormalizado)

    validarMetadata(metadata, grupoNormalizado)

    // Consulta o vínculo PN/LID usando a API do próprio Baileys.
    if (typeof sock.onWhatsApp !== 'function') {
      throw new Error(
        'A versão do Baileys não disponibiliza onWhatsApp().'
      )
    }

    // O Baileys espera o telefone internacional validado,
    // sem o domínio do JID.
    const contatos = await sock.onWhatsApp(telefoneConsulta)

    if (!Array.isArray(contatos)) {
      throw new Error(
        'O WhatsApp não retornou dados para o telefone consultado.'
      )
    }

    const formatosAlvo = new Set(
      telefonesEquivalentes(telefoneConsulta)
    )

    // Aceita somente contatos existentes com JID telefônico válido.
    const contatosCorrespondentes = contatos.filter(contato => {
      if (contato?.exists !== true) return false

      const jidContato = normalizarJid(contato.jid)

      if (
        !jidContato ||
        !jidContato.endsWith('@s.whatsapp.net')
      ) {
        return false
      }

      const telefoneContato = normalizarTelefone(jidContato)

      if (!telefoneContato) return false

      return telefonesEquivalentes(telefoneContato).some(
        formato => formatosAlvo.has(formato)
      )
    })

    if (contatosCorrespondentes.length !== 1) {
      throw new Error(
        'Não foi possível confirmar um vínculo único entre o telefone e o contato WhatsApp.'
      )
    }

    const contato = contatosCorrespondentes[0]
    const participantPn = normalizarJid(contato.jid)
    const lid = normalizarJid(contato.lid)

    if (!participantPn) {
      throw new Error(
        'O WhatsApp não retornou um identificador PN válido.'
      )
    }

    if (
      !telefonesSaoEquivalentes(
        normalizarTelefone(participantPn),
        telefoneConsulta
      )
    ) {
      throw new Error(
        'O identificador PN retornado não corresponde ao telefone consultado.'
      )
    }

    if (metadata.addressingMode === 'lid') {
      if (!lid || !lid.endsWith('@lid')) {
        throw new Error(
          'O grupo utiliza addressingMode LID, mas o WhatsApp não retornou um LID válido para o participante.'
        )
      }

      return {
        participantId: lid,
        participantPn,
        addressingMode: 'lid'
      }
    }

    if (metadata.addressingMode === 'pn') {
      return {
        participantId: participantPn,
        participantPn,
        addressingMode: 'pn'
      }
    }

    // Não presume PN nem LID quando o modo não é conhecido.
    throw new Error(
      `Modo de endereçamento do grupo não reconhecido: ${metadata.addressingMode ?? 'não informado'}. Operação bloqueada.`
    )
  }

  async function consultarGrupo(
    groupJid,
    telefone,
    participanteId = null
  ) {
    const sock = socket()
    const grupoNormalizado = validarJidGrupo(groupJid)

    const metadata = await sock.groupMetadata(grupoNormalizado)

    validarMetadata(metadata, grupoNormalizado)

    const participantes = metadata.participants

    const jidTelefone = criarJidTelefone(telefone)

    const resolucao = await resolverIdentificadorParaGrupo(
      sock,
      grupoNormalizado,
      jidTelefone,
      metadata
    )

    const formatosAlvo = new Set(
      telefonesEquivalentes(resolucao.participantPn)
    )

    const idsResolvidos = new Set([
      resolucao.participantPn,
      resolucao.participantId
    ].filter(Boolean))

    const idConhecido = participanteId
      ? normalizarJid(participanteId)
      : null

    if (participanteId && !idConhecido) {
      throw new Error(
        'O identificador conhecido do participante é inválido.'
      )
    }

    const idsParaConsulta = new Set([
      ...idsResolvidos,
      ...(idConhecido ? [idConhecido] : [])
    ])

    // Identificação pelo telefone.
    const encontradosPorTelefone = participantes.filter(
      participante =>
        participantePossuiTelefoneAlvo(
          participante,
          formatosAlvo
        )
    )

    // Identificação pelo PN/LID retornado por onWhatsApp.
    const encontradosPorResolucao = participantes.filter(
      participante =>
        participanteCorrespondeAIds(
          participante,
          idsResolvidos
        )
    )

    // O ID conhecido precisa apontar para o mesmo participante.
    const encontradosPorId = idConhecido
      ? participantes.filter(participante =>
          identificadoresDoParticipante(participante)
            .includes(idConhecido)
        )
      : []

    const participantesUnicos = [...new Set([
      ...encontradosPorTelefone,
      ...encontradosPorResolucao,
      ...encontradosPorId
    ])]

    const encontrados = participantesUnicos

    const participantesComTelefoneConflitante =
      participantesUnicos.filter(
        possuiTelefonesConflitantes
      )

    const participantePorTelefone =
      encontradosPorTelefone.length === 1
        ? encontradosPorTelefone[0]
        : null

    const encontradosPorIdentificador = [...new Set([
      ...encontradosPorResolucao,
      ...encontradosPorId
    ])]

    const participantePorId =
      encontradosPorIdentificador.length === 1
        ? encontradosPorIdentificador[0]
        : null

    const conflitoEntreFontes = Boolean(
      participantePorTelefone &&
      participantePorId &&
      participantePorTelefone !== participantePorId
    )

    const conflitoIdentificacao = Boolean(
      participantesComTelefoneConflitante.length > 0 ||
      conflitoEntreFontes
    )

    const identificacaoAmbigua = Boolean(
      participantesUnicos.length > 1 ||
      encontradosPorTelefone.length > 1 ||
      encontradosPorIdentificador.length > 1
    )

    const participanteIdentificado =
      !conflitoIdentificacao && !identificacaoAmbigua
        ? participantePorTelefone || participantePorId
        : null

    const statusIdentificacao = conflitoIdentificacao
      ? 'conflito'
      : identificacaoAmbigua
        ? 'multipla'
        : participanteIdentificado
          ? 'inequivoca'
          : 'ausente'

    const alvoAindaPresente = Boolean(
      participanteIdentificado
    )

    // Identificação do próprio bot.
    const idsBot = new Set(
      [sock.user?.id, sock.user?.lid]
        .map(normalizarJid)
        .filter(Boolean)
    )

    const bot = participantes.find(participante =>
      identificadoresDoParticipante(participante)
        .some(id => idsBot.has(id))
    )

    const participantesSemTelefone = participantes.filter(
      participante =>
        !telefoneDoParticipante(participante) &&
        identificadoresDoParticipante(participante)
          .some(id => id.endsWith('@lid'))
    ).length

    return {
      quantidade: participantes.length,
      encontrados,
      alvoAindaPresente,
      statusIdentificacao,

      // Só existe identificação inequívoca quando
      // exatamente um participante foi identificado.
      identificacaoInequivoca:
        statusIdentificacao === 'inequivoca',

      identificacaoAmbigua,
      conflitoIdentificacao,
      participantesSemTelefone,
      botAdministrador: Boolean(bot?.admin),
      participanteIdentificado,

      // PN telefônico associado ao contato.
      participanteJid: participanteIdentificado
        ? resolucao.participantPn
        : null,

      // Identificador utilizado pelo grupo conforme addressingMode.
      participanteId: participanteIdentificado
        ? resolucao.participantId
        : null,

      addressingMode: resolucao.addressingMode
    }
  }

  async function removerParticipante(
    groupJid,
    participantId,
    { onMutationStart } = {}
  ) {
    const sock = socket()
    const grupoNormalizado = validarJidGrupo(groupJid)

    const jidTelefone = normalizarJid(participantId)

    if (
      !jidTelefone ||
      !jidTelefone.endsWith('@s.whatsapp.net')
    ) {
      throw new Error(
        'Identificador telefônico do participante inválido.'
      )
    }

    // Reconsulta os metadados imediatamente antes da operação.
    const metadata = await sock.groupMetadata(grupoNormalizado)

    validarMetadata(metadata, grupoNormalizado)

    const resolucao = await resolverIdentificadorParaGrupo(
      sock,
      grupoNormalizado,
      jidTelefone,
      metadata
    )

    const formatosAlvo = new Set(
      telefonesEquivalentes(resolucao.participantPn)
    )

    const idsResolvidos = new Set([
      resolucao.participantPn,
      resolucao.participantId
    ])

    const encontradosPorTelefone = metadata.participants.filter(
      participante =>
        participantePossuiTelefoneAlvo(
          participante,
          formatosAlvo
        )
    )

    const encontradosPorId = metadata.participants.filter(
      participante =>
        participanteCorrespondeAIds(
          participante,
          idsResolvidos
        )
    )

    const participantesUnicos = [...new Set([
      ...encontradosPorTelefone,
      ...encontradosPorId
    ])]

    if (
      participantesUnicos.some(possuiTelefonesConflitantes)
    ) {
      throw new Error(
        'Não foi possível confirmar a identidade do participante antes da remoção.'
      )
    }

    if (
      encontradosPorTelefone.length > 1 ||
      encontradosPorId.length > 1 ||
      participantesUnicos.length > 1
    ) {
      throw new Error(
        'A identificação do participante ficou ambígua antes da remoção.'
      )
    }

    if (participantesUnicos.length === 0) {
      // O participante já está ausente.
      // O worker fará a consulta posterior e decidirá a confirmação.
      return []
    }

    if (
      encontradosPorTelefone.length === 1 &&
      encontradosPorId.length === 1 &&
      encontradosPorTelefone[0] !== encontradosPorId[0]
    ) {
      throw new Error(
        'O telefone e o identificador PN/LID apontam para participantes diferentes.'
      )
    }

    await onMutationStart?.()

    return sock.groupParticipantsUpdate(
      grupoNormalizado,
      [resolucao.participantId],
      'remove'
    )
  }

  /**
   * Solicita a inclusão de um participante.
   *
   * O identificador é resolvido conforme o addressingMode
   * atual do grupo. A confirmação depende de consulta
   * posterior ao grupo pelo worker.
   */
  async function adicionarParticipante(
    groupJid,
    participantId,
    { onMutationStart } = {}
  ) {
    const sock = socket()
    const grupoNormalizado = validarJidGrupo(groupJid)

    const jidTelefone = normalizarJid(participantId)

    if (
      !jidTelefone ||
      !jidTelefone.endsWith('@s.whatsapp.net')
    ) {
      throw new Error(
        'Identificador de telefone do participante inválido.'
      )
    }

    const metadata = await sock.groupMetadata(grupoNormalizado)

    validarMetadata(metadata, grupoNormalizado)

    const resolucao = await resolverIdentificadorParaGrupo(
      sock,
      grupoNormalizado,
      jidTelefone,
      metadata
    )

    const formatosAlvo = new Set(
      telefonesEquivalentes(resolucao.participantPn)
    )

    const idsResolvidos = new Set([
      resolucao.participantPn,
      resolucao.participantId
    ])

    const encontradosPorTelefone = metadata.participants.filter(
      participante =>
        participantePossuiTelefoneAlvo(
          participante,
          formatosAlvo
        )
    )

    const encontradosPorId = metadata.participants.filter(
      participante =>
        participanteCorrespondeAIds(
          participante,
          idsResolvidos
        )
    )

    const participantesUnicos = [...new Set([
      ...encontradosPorTelefone,
      ...encontradosPorId
    ])]

    if (
      participantesUnicos.some(possuiTelefonesConflitantes)
    ) {
      throw new Error(
        'Não foi possível confirmar a identidade do participante antes da inclusão.'
      )
    }

    if (
      encontradosPorTelefone.length > 1 ||
      encontradosPorId.length > 1 ||
      participantesUnicos.length > 1
    ) {
      throw new Error(
        'A identificação do participante ficou ambígua antes da inclusão.'
      )
    }

    if (participantesUnicos.length > 0) {
      throw new Error(
        'O participante já está presente no grupo. Inclusão bloqueada.'
      )
    }

    await onMutationStart?.()

    return sock.groupParticipantsUpdate(
      grupoNormalizado,
      [resolucao.participantId],
      'add'
    )
  }

  return {
    consultarGrupo,
    removerParticipante,
    adicionarParticipante
  }
}
