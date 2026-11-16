
import { createWhatsApp } from './whatsapp.js'
import { createBaileysGroupAdapter } from './baileysGrupos.js'

const GROUP_JID = (process.env.WA_DIAGNOSTICO_GRUPO_ID || '').trim()
const TELEFONE_ALVO = (process.env.WA_DIAGNOSTICO_TELEFONE || '').trim()

if (!/^\d+@g\.us$/.test(GROUP_JID)) {
  throw new Error('Defina WA_DIAGNOSTICO_GRUPO_ID com o JID do grupo.')
}

if (!/^\d{10,15}$/.test(TELEFONE_ALVO)) {
  throw new Error('Defina WA_DIAGNOSTICO_TELEFONE com um telefone válido.')
}

const wa = createWhatsApp({
  onLoggedOut: () => {
    console.error('Sessão WhatsApp encerrada.')
  }
})

const adapter = createBaileysGroupAdapter(wa)

function mascararTelefone(valor) {
  if (!valor) return 'indisponível'

  const digitos = String(valor).replace(/\D/g, '')

  return digitos.length >= 4
    ? `*******${digitos.slice(-4)}`
    : 'indisponível'
}

function mascararIdentificador(valor) {
  if (!valor) return 'indisponível'

  const texto = String(valor)

  if (texto.includes('@')) {
    const [usuario, servidor] = texto.split('@')

    return `${mascararTelefone(usuario)}@${servidor}`
  }

  return mascararTelefone(texto)
}

function normalizarParaDiagnostico(valor) {
  if (!valor) return null

  const texto = String(valor)

  // Um LID não é um telefone.
  if (texto.includes('@lid')) return null

  const digitos = texto
    .split('@')[0]
    .split(':')[0]
    .replace(/\D/g, '')

  if (!digitos) return null

  if (digitos.length === 10 || digitos.length === 11) {
    return `55${digitos}`
  }

  return digitos
}

function compararTelefones(valor) {
  const normalizado = normalizarParaDiagnostico(valor)
  const alvo = normalizarParaDiagnostico(TELEFONE_ALVO)

  return {
    telefone: mascararTelefone(normalizado),
    quantidadeDigitos: normalizado?.length ?? 0,
    correspondeAoAlvo: normalizado === alvo
  }
}

async function main() {
  try {
    console.log('VALIDAÇÃO DE LEITURA DO GRUPO')
    console.log('Nenhuma alteração será executada.')

    wa.start()

    await wa.waitOpen(120000)

    console.log('WhatsApp conectado.')

    const metadata = await wa.socket().groupMetadata(GROUP_JID)

    if (!metadata || metadata.id !== GROUP_JID) {
      throw new Error(
        'O grupo retornado não corresponde ao JID solicitado.'
      )
    }

    console.log('\nESTRUTURA DOS PARTICIPANTES')

    for (const participante of metadata.participants ?? []) {
      console.log({
        campos: Object.keys(participante),

        id: mascararIdentificador(participante.id),
        jid: mascararIdentificador(participante.jid),
        lid: mascararIdentificador(participante.lid),

        phoneNumber: mascararIdentificador(
          participante.phoneNumber
        ),

        diagnosticoJid: compararTelefones(
          participante.jid
        ),

        diagnosticoId: compararTelefones(
          participante.id
        ),

        diagnosticoPhoneNumber: compararTelefones(
          participante.phoneNumber
        ),

        admin: participante.admin ?? null
      })
    }

    console.log('\nTELEFONE CADASTRADO')
    console.log(compararTelefones(TELEFONE_ALVO))

    const estado = await adapter.consultarGrupo(
      GROUP_JID,
      TELEFONE_ALVO
    )

    console.log('\nRESULTADO DA CONSULTA')
    console.log({
      grupo: GROUP_JID,
      quantidade: estado.quantidade,
      correspondencias: estado.encontrados.length,
      participanteAindaPresente: estado.alvoAindaPresente,
      participantesLidSemTelefone:
        estado.participantesSemTelefone,
      botAdministrador: estado.botAdministrador
    })

    console.log('\nVALIDAÇÃO FINAL')

    const aprovado =
      estado.encontrados.length === 1 &&
      estado.alvoAindaPresente &&
      estado.participantesSemTelefone === 0 &&
      estado.botAdministrador

    if (aprovado) {
      console.log('VALIDAÇÃO APROVADA')
      console.log(
        'O participante foi identificado sem ambiguidade.'
      )
      console.log('O bot possui permissão administrativa.')
    } else {
      console.log('VALIDAÇÃO NÃO APROVADA')
      console.log('Verifique os diagnósticos apresentados acima.')
    }
  } catch (erro) {
    console.error('\nERRO NA VALIDAÇÃO:')
    console.error(erro.message)
  } finally {
    wa.stop()
  }
}

main()
