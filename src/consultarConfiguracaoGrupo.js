
import { createWhatsApp } from './whatsapp.js'

const GRUPO_ID = (process.env.WA_DIAGNOSTICO_GRUPO_ID || '').trim()

if (!/^\d+@g\.us$/.test(GRUPO_ID)) {
  throw new Error('Defina WA_DIAGNOSTICO_GRUPO_ID com o JID do grupo.')
}

function normalizarJid(valor) {
  if (typeof valor !== 'string' || !valor.includes('@')) {
    return null
  }

  const [usuario, dominio] = valor.split('@')
  return `${usuario.split(':')[0]}@${dominio}`.toLowerCase()
}

function identificarBot(sock, participantes) {
  const usuario = sock.user

  const identificadoresBot = new Set(
    [usuario?.id, usuario?.lid]
      .map(normalizarJid)
      .filter(Boolean)
  )

  if (!identificadoresBot.size) {
    return 'Não foi possível identificar o número conectado.'
  }

  const participanteBot = participantes.find(participante => {
    const identificadoresParticipante = [
      participante.id,
      participante.jid,
      participante.lid
    ]
      .map(normalizarJid)
      .filter(Boolean)

    return identificadoresParticipante.some(id =>
      identificadoresBot.has(id)
    )
  })

  if (!participanteBot) {
    return 'Bot não encontrado na lista de participantes.'
  }

  if (participanteBot.admin === 'superadmin') {
    return 'Sim — administrador principal.'
  }

  if (participanteBot.admin === 'admin') {
    return 'Sim — administrador.'
  }

  return 'Não — participante sem privilégios administrativos.'
}

const wa = createWhatsApp()

try {
  console.log('Iniciando consulta somente leitura...')

  wa.start()
  await wa.waitOpen(120000)

  const sock = wa.socket()

  if (!sock) {
    throw new Error('Socket do WhatsApp indisponível.')
  }

  console.log('Consultando metadados do grupo...')

  const grupo = await sock.groupMetadata(GRUPO_ID)

  if (!grupo || grupo.id !== GRUPO_ID) {
    throw new Error('Não foi possível validar o grupo consultado.')
  }

  console.log('\n========== CONFIGURAÇÃO DO GRUPO ==========')
  console.log(`Nome: ${grupo.subject}`)
  console.log(`ID: ${grupo.id}`)
  console.log(`Participantes: ${grupo.participants.length}`)

  console.log(
    `Todos podem adicionar: ${
      grupo.memberAddMode ? 'Sim' : 'Não'
    }`
  )

  console.log(
    `Aprovação de entrada habilitada: ${
      grupo.joinApprovalMode ? 'Sim' : 'Não'
    }`
  )

  console.log(
    `Bot é administrador: ${
      identificarBot(sock, grupo.participants)
    }`
  )

  console.log('\nConsulta concluída.')

} catch (erro) {
  console.error('\nErro na consulta:', erro.message)
  process.exitCode = 1

} finally {
  wa.stop()
}
