function validarJidGrupo(valor) {
  if (typeof valor !== 'string' || !/^[\w.-]+@g\.us$/.test(valor)) {
    throw new Error('Identificador de grupo inválido retornado pelo WhatsApp.')
  }

  return valor
}

function validarParticipantes(participantes) {
  if (!Array.isArray(participantes) || participantes.length < 1) {
    throw new Error(
      'A criação do grupo exige ao menos um participante inicial elegível.'
    )
  }

  const unicos = [...new Set(participantes)]

  if (
    unicos.length !== participantes.length ||
    unicos.some(jid =>
      typeof jid !== 'string' || !/^\d+@s\.whatsapp\.net$/.test(jid)
    )
  ) {
    throw new Error('A lista de participantes iniciais é inválida ou duplicada.')
  }

  return unicos
}

export function createBaileysGroupCreationAdapter(wa) {
  function socket() {
    if (!wa?.isOpen?.()) {
      throw new Error('WhatsApp não está conectado.')
    }

    const sock = wa.socket()

    if (!sock) {
      throw new Error('Socket do WhatsApp indisponível.')
    }

    return sock
  }

  async function validarDisponibilidade() {
    const sock = socket()
    if (typeof sock.groupCreate !== 'function') {
      throw new Error('A versão conectada do Baileys não oferece groupCreate().')
    }
    if (typeof sock.groupMetadata !== 'function') {
      throw new Error('A versão conectada do Baileys não oferece groupMetadata().')
    }
    return true
  }

  async function criarGrupo(
    subject,
    participantes,
    { onMutationStart } = {}
  ) {
    if (typeof subject !== 'string' || !subject.trim()) {
      throw new Error('O nome do grupo é obrigatório.')
    }

    const lista = validarParticipantes(participantes)
    const sock = socket()

    if (typeof sock.groupCreate !== 'function') {
      throw new Error('A versão conectada do Baileys não oferece groupCreate().')
    }

    // A partir daqui a chamada externa pode criar o grupo.
    // Qualquer erro posterior exige reconciliação, nunca repetição automática.
    onMutationStart?.()

    const resultado = await sock.groupCreate(subject.trim(), lista)
    const id = validarJidGrupo(resultado?.id)

    return {
      id,
      subject: resultado.subject ?? subject.trim()
    }
  }

  async function consultarGrupo(groupJid) {
    const id = validarJidGrupo(groupJid)
    const sock = socket()

    if (typeof sock.groupMetadata !== 'function') {
      throw new Error('A versão conectada do Baileys não oferece groupMetadata().')
    }

    const metadata = await sock.groupMetadata(id)

    if (
      !metadata ||
      metadata.id !== id ||
      !Array.isArray(metadata.participants)
    ) {
      throw new Error('O WhatsApp não retornou metadados válidos para o grupo.')
    }

    return metadata
  }

  return {
    validarDisponibilidade,
    criarGrupo,
    consultarGrupo
  }
}
