import { LIMITE_LOTE_WHATSAPP } from './limitesGrupoWhatsApp.js'
import { candidatoPnBrasileiro, confirmarAliasPnBrasileiro, normalizarJid, normalizarTelefone } from './baileysGrupos.js'

function normalizarPn(valor) {
  const telefone = normalizarTelefone(valor)
  return telefone ? telefone + '@s.whatsapp.net' : null
}

function normalizarLid(valor) {
  const jid = normalizarJid(valor)
  return jid?.endsWith('@lid') ? jid : null
}

export function classificarParticipantesIniciais(metadata, participantes) {
  const modo = metadata.addressingMode
  const registros = metadata.participants ?? []
  const ids = registros.map(registro => {
    const telefone = registro?.phoneNumber
    const pn = [registro?.id, registro?.jid,
      telefone
    ].map(normalizarPn).filter(Boolean)
    const lid = [registro?.id, registro?.jid, registro?.lid].map(normalizarLid).filter(Boolean)
    return { pn: new Set(pn), lid: new Set(lid) }
  })
  const pns = p => new Set([p.jid, p.pnConfirmado].filter(Boolean))
  const conferePn = (id, p) => [...id.pn].some(pn => pns(p).has(pn))
  const reivindicacoes = ids.map(id => participantes.filter(p => conferePn(id, p) || (p.lid && id.lid.has(p.lid))).length)
  const pnCoerente = id => id.pn.size <= 1 || participantes.some(p => [...id.pn].every(pn => pns(p).has(pn)))
  const listaSemConflito = ids.every(id => pnCoerente(id) && id.lid.size <= 1)
  const noModo = ids.flatMap(id => id[modo]?.size === 1 ? [...id[modo]] : [])
  const listaComparavel = listaSemConflito && registros.length > 0 && metadata.size === registros.length &&
    noModo.length === registros.length && new Set(noModo).size === registros.length

  return participantes.map(p => {
    const { aluno_id, jid, lid } = p
    const alvo = modo === 'lid' ? lid : modo === 'pn' ? jid : null
    const candidatos = alvo ? ids.filter(id => conferePn(id, p) || (lid && id.lid.has(lid))) : []
    const [candidato] = candidatos
    let status = 'inconclusivo'
    if (alvo && candidatos.length === 0 && listaComparavel) status = 'ausente'
    if (alvo && candidatos.length === 1 && (modo === 'pn' ? conferePn(candidato, p) : candidato.lid.has(alvo)) &&
        reivindicacoes[ids.indexOf(candidato)] === 1 && candidato.lid.size <= 1 &&
        (!jid || [...candidato.pn].every(pn => pns(p).has(pn))) &&
        (!lid || !candidato.lid.size || candidato.lid.has(lid))) status = 'presente'
    return { aluno_id, status, identificador: alvo, lista_comparavel: listaComparavel }
  })
}

function validarJidGrupo(valor) {
  if (typeof valor !== 'string' || !/^\d+(?:-\d+)?@g\.us$/.test(valor)) {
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
  if (participantes.length > LIMITE_LOTE_WHATSAPP) {
    throw new Error(`O lote inicial comporta até ${LIMITE_LOTE_WHATSAPP} participantes.`)
  }

  const unicos = [...new Set(participantes)]

  if (
    unicos.length !== participantes.length ||
    unicos.some(jid =>
      typeof jid !== 'string' || normalizarPn(jid) !== jid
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

  async function resolverParticipantesIniciais(participantes) {
    const sock = socket()
    if (typeof sock.onWhatsApp !== 'function') {
      throw new Error('A sessão não oferece resolução de participantes.')
    }

    return Promise.all(participantes.map(async ({ aluno_id, jid }) => {
      const consultar = async pn => {
        const resposta = await sock.onWhatsApp(normalizarTelefone(pn))
        if (!Array.isArray(resposta) || resposta.length !== 1 || resposta[0]?.exists !== true) {
          throw new Error('Consulta de identidade sem uma conta WhatsApp inequívoca.')
        }
        const lid = normalizarLid(resposta[0].lid)
        if (resposta[0].lid != null && !lid) throw new Error('LID inicial invalido.')
        return { pn: normalizarPn(resposta[0].jid), lid }
      }
      const { pn, lid } = await consultar(jid)
      if (pn === jid) return { aluno_id, jid, lid }
      const cadastrado = normalizarTelefone(jid), retornado = normalizarTelefone(pn)
      if (!candidatoPnBrasileiro(cadastrado, retornado) && !candidatoPnBrasileiro(retornado, cadastrado)) {
        throw new Error('PN inicial diverge do cadastro fora da equivalência brasileira.')
      }
      if (!await confirmarAliasPnBrasileiro(sock, cadastrado, retornado, lid)) {
        throw new Error('Equivalência brasileira sem confirmação pelo mesmo LID.')
      }
      return { aluno_id, jid, lid, pnConfirmado: pn }
    }))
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

  function identificarAdministrador(metadata) {
    const { user } = socket()
    const conta = { jid: normalizarPn(user?.id), lid: normalizarLid(user?.lid) || normalizarLid(user?.id) }
    const evidencias = metadata.participants.filter(registro =>
      classificarParticipantesIniciais({ ...metadata, participants: [registro] }, [conta])[0].status === 'presente')
    const candidatos = metadata.participants.filter(registro => [registro.id, registro.jid, registro.phoneNumber, registro.lid]
      .some(valor => (conta.jid && normalizarPn(valor) === conta.jid) || (conta.lid && normalizarLid(valor) === conta.lid)))
    const [bot] = evidencias
    if (candidatos.length !== 1 || evidencias.length !== 1 || !['admin', 'superadmin'].includes(bot?.admin)) return null
    return { jid: metadata.addressingMode === 'lid' ? conta.lid : conta.jid, papel: bot.admin }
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


  // A listagem serve apenas para triagem. Os metadados consultáveis
  // não contêm a chave gerada internamente pelo Baileys em groupCreate.
  async function investigarCriacaoSemJid({ operacaoId, inicio, nome, participantes, referencia }) {
    const inicioMs = Date.parse(inicio)
    if (typeof operacaoId !== 'string' || !operacaoId ||
        !Number.isFinite(inicioMs) || typeof nome !== 'string' || !nome.trim() ||
        !Array.isArray(participantes)) {
      throw new Error('Dados da investigação inválidos.')
    }

    const sock = socket()
    if (typeof sock.groupFetchAllParticipating !== 'function') {
      throw new Error('A sessão não oferece listagem de grupos.')
    }
    const grupos = await sock.groupFetchAllParticipating()
    if (!grupos || typeof grupos !== 'object' || Array.isArray(grupos)) {
      throw new Error('Listagem de grupos inválida.')
    }

    const candidatos = []
    let metadadosInconclusivos = 0
    for (const [jid, resumo] of Object.entries(grupos)) {
      if (jid !== resumo?.id || !Array.isArray(resumo.participants) || !/^[0-9]+(?:-[0-9]+)?@g[.]us$/.test(jid)) {
        metadadosInconclusivos++
        continue
      }
      // O horário do servidor externo é auxiliar e pode divergir do banco.
      const nomeCoincide = resumo.subject === nome || (referencia && resumo.subject?.endsWith(' [MG-' + referencia + ']'))
      if (!referencia && !nomeCoincide && Number.isFinite(resumo.creation) &&
          resumo.creation > 0 && resumo.creation < Math.floor(inicioMs / 1000)) continue

      const presenca = classificarParticipantesIniciais(resumo, participantes)
      if (!nomeCoincide && !presenca.some(p => p.status === 'presente')) continue

      try {
        const detalhe = await consultarGrupo(jid)
        const confirmados = classificarParticipantesIniciais(detalhe, participantes)
        candidatos.push({
          jid,
          nome_confere: detalhe.subject === nome,
          criador_confere: Boolean(normalizarPn(sock.user?.id) &&
            [detalhe.owner, detalhe.ownerJid].some(id => normalizarPn(id) === normalizarPn(sock.user?.id))),
          referencia_confere: Boolean(referencia && detalhe.subject?.endsWith(' [MG-' + referencia + ']')),
          criado_em_segundos: Number.isFinite(detalhe.creation) && detalhe.creation > 0 ? detalhe.creation : null,
          bot_admin: identificarAdministrador(detalhe) !== null,
          participantes: {
            presentes: confirmados.filter(p => p.status === 'presente').length,
            ausentes: confirmados.filter(p => p.status === 'ausente').length,
            inconclusivos: confirmados.filter(p => p.status === 'inconclusivo').length
          }
        })
      } catch {
        metadadosInconclusivos++
      }
    }

    return {
      operacao_id: operacaoId,
      consulta: 'grupos_da_conta_e_metadados',
      estado: 'indeterminado',
      motivo: candidatos.length > 1 ? 'multiplos_candidatos' :
        candidatos.length === 1 ? 'sem_correlacao_determinante' : 'sem_candidato_confirmado',
      metadados_inconclusivos: metadadosInconclusivos,
      candidatos
    }
  }

  return {
    validarDisponibilidade,
    contaCriacao: () => normalizarPn(socket().user?.id),
    resolverParticipantesIniciais,
    criarGrupo,
    consultarGrupo,
    investigarCriacaoSemJid,
    identificarAdministrador
  }
}
