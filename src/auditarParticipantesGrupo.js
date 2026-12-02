
throw new Error('Ferramenta administrativa bloqueada ate homologacao e autorizacao especificas.')

const { createClient } = await import('@supabase/supabase-js')
const { createWhatsApp } = await import('./whatsapp.js')
import { mascarar } from './util.js'

const env = process.env
const supabaseUrl = env.SUPABASE_URL
const supabaseKey = env.SUPABASE_SECRET_KEY

const argumentos = process.argv.slice(2)

const nomeGrupo = (argumentos[0] || '').trim()
const telefoneAlvo = (argumentos[1] || '').trim()

if (!nomeGrupo || !/^\d{10,15}$/.test(telefoneAlvo)) {
  throw new Error(
    'Uso: npm run auditar-participantes -- "Nome exato do grupo" DDI+DDD+telefone'
  )
}

if (!supabaseUrl || !supabaseKey || supabaseKey === 'COLE_SUA_CHAVE_AQUI') {
  console.error('Configure SUPABASE_URL e SUPABASE_SECRET_KEY no .env')
  process.exit(1)
}

const supabase = createClient(supabaseUrl, supabaseKey, {
  auth: {
    persistSession: false,
    autoRefreshToken: false
  }
})

const wa = createWhatsApp({
  onLoggedOut: () => {
    console.error('Sessao encerrada. Reautentique com npm run conectar.')
    process.exit(1)
  }
})

function normalizarTelefone(valor) {
  if (!valor) return null

  const texto = String(valor)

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

function telefonesEquivalentes(valor) {
  const telefone = normalizarTelefone(valor)

  if (!telefone) return []

  const formatos = new Set([telefone])

  if (
    telefone.length === 13 &&
    telefone.startsWith('55') &&
    telefone[4] === '9'
  ) {
    formatos.add(
      telefone.slice(0, 4) + telefone.slice(5)
    )
  }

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
    if (campo.includes('@lid')) continue

    if (
      campo.endsWith('@s.whatsapp.net') ||
      /^\+?[\d\s().-]+$/.test(campo)
    ) {
      const telefone = normalizarTelefone(campo)

      if (telefone) {
        telefones.add(telefone)
      }
    }
  }

  return [...telefones]
}

function mascararIdentificador(valor) {
  if (typeof valor !== 'string' || !valor) {
    return 'indisponivel'
  }

  const [usuario, servidor] = valor.split('@')

  if (!servidor) {
    return mascarar(valor)
  }

  const parteMascarada = usuario.length > 8
    ? `${usuario.slice(0, 4)}...${usuario.slice(-4)}`
    : `${usuario.slice(0, 2)}...`

  return `${parteMascarada}@${servidor}`
}

function identificarCampos(participante) {
  return {
    id: mascararIdentificador(participante.id),
    jid: mascararIdentificador(participante.jid),
    lid: mascararIdentificador(participante.lid),
    phoneNumber: participante.phoneNumber
      ? mascarar(normalizarTelefone(participante.phoneNumber))
      : 'indisponivel',
    admin: participante.admin ?? null
  }
}

async function auditar() {
  console.log('======================================')
  console.log('AUDITORIA DE PARTICIPANTES - SOMENTE LEITURA')
  console.log('======================================')
  console.log(`Grupo: ${nomeGrupo}`)
  console.log(`Telefone alvo: ${mascarar(normalizarTelefone(telefoneAlvo))}`)

  const formatosAlvo = new Set(
    telefonesEquivalentes(telefoneAlvo)
  )

  if (!formatosAlvo.size) {
    throw new Error('Telefone alvo invalido.')
  }

  // Consulta o cadastro do grupo no Supabase.
  const { data: grupo, error: erroGrupo } = await supabase
    .from('grupos_whatsapp')
    .select('id, nome, whatsapp_group_id, autorizado, modo_operacao')
    .eq('nome', nomeGrupo)
    .maybeSingle()

  if (erroGrupo) throw erroGrupo

  if (!grupo) {
    throw new Error(`Grupo "${nomeGrupo}" nao encontrado no Supabase.`)
  }

  if (!grupo.whatsapp_group_id) {
    throw new Error('Grupo sem whatsapp_group_id cadastrado.')
  }

  console.log(`Grupo cadastrado: ${grupo.nome}`)
  console.log(`JID: ${grupo.whatsapp_group_id}`)
  console.log(`Autorizado: ${grupo.autorizado}`)
  console.log(`Modo: ${grupo.modo_operacao}`)

  // Conecta ao WhatsApp.
  wa.start()
  await wa.waitOpen(120000)

  console.log('\nWhatsApp conectado.')
  console.log('Consultando metadados atualizados do grupo...')

  const metadata = await wa.socket().groupMetadata(
    grupo.whatsapp_group_id
  )

  if (
    !metadata ||
    metadata.id !== grupo.whatsapp_group_id
  ) {
    throw new Error(
      'Os metadados retornados nao correspondem ao grupo cadastrado.'
    )
  }

  const participantes = metadata.participants ?? []

  console.log(`Participantes encontrados: ${participantes.length}`)

  // Consulta os alunos cadastrados. Somente leitura.
  const { data: alunos, error: erroAlunos } = await supabase
    .from('alunos')
    .select('id, nome, telefone')

  if (erroAlunos) throw erroAlunos

  const encontrados = []
  const desconhecidos = []
  const ambiguos = []
  const semTelefone = []
  const alunosEncontrados = new Set()
  const telefonesParticipantes = new Set()

  let correspondenciasAlvo = []

  for (const participante of participantes) {
    const telefones = telefonesDoParticipante(participante)

    if (telefones.length !== 1) {
      semTelefone.push(participante)
      continue
    }

    const telefone = telefones[0]
    const formatosParticipante = new Set(
      telefonesEquivalentes(telefone)
    )

    for (const formato of formatosParticipante) {
      telefonesParticipantes.add(formato)
    }

    const correspondeAoAlvo = [...formatosParticipante].some(
      formato => formatosAlvo.has(formato)
    )

    if (correspondeAoAlvo) {
      correspondenciasAlvo.push({
        participante,
        telefone
      })
    }

    const correspondentes = (alunos ?? []).filter(aluno => {
      const formatosAluno = telefonesEquivalentes(aluno.telefone)

      return formatosAluno.some(
        formato => formatosParticipante.has(formato)
      )
    })

    if (correspondentes.length === 1) {
      const aluno = correspondentes[0]

      encontrados.push({ aluno, telefone })
      alunosEncontrados.add(aluno.id)
    } else if (correspondentes.length > 1) {
      ambiguos.push({ telefone, alunos: correspondentes })
    } else {
      desconhecidos.push(telefone)
    }
  }

  console.log('\n======================================')
  console.log('RESULTADO DO TELEFONE INFORMADO')
  console.log('======================================')

  if (correspondenciasAlvo.length === 0) {
    console.log('Telefone informado nao encontrado entre os participantes.')
  } else {
    console.log(
      `Correspondencias encontradas: ${correspondenciasAlvo.length}`
    )

    for (const item of correspondenciasAlvo) {
      console.log('Participante correspondente:')
      console.log(JSON.stringify(
        identificarCampos(item.participante),
        null,
        2
      ))
    }
  }

  console.log('\n=== PARTICIPANTES SEM TELEFONE IDENTIFICAVEL ===')
  console.log(`Quantidade: ${semTelefone.length}`)

  for (const participante of semTelefone) {
    console.log(
      JSON.stringify(identificarCampos(participante))
    )
  }

  console.log('\n=== PARTICIPANTES IDENTIFICADOS ===')

  for (const item of encontrados) {
    console.log(
      `[CADASTRADO] ${item.aluno.nome} - ${mascarar(item.telefone)}`
    )
  }

  console.log('\n=== PARTICIPANTES SEM CADASTRO ===')

  for (const telefone of desconhecidos) {
    console.log(`[SEM CADASTRO] ${mascarar(telefone)}`)
  }

  console.log('\n=== TELEFONES COM CADASTRO DUPLICADO ===')

  for (const item of ambiguos) {
    console.log(`Telefone: ${mascarar(item.telefone)}`)

    for (const aluno of item.alunos) {
      console.log(`  - ${aluno.nome}`)
    }
  }

  const ausentes = (alunos ?? []).filter(aluno => {
    const formatos = telefonesEquivalentes(aluno.telefone)

    return (
      formatos.length > 0 &&
      !formatos.some(formato => telefonesParticipantes.has(formato))
    )
  })

  console.log('\n=== TELEFONE INFORMADO NO GRUPO ===')

  if (correspondenciasAlvo.length === 1) {
    console.log('Uma correspondencia unica pelo telefone informado foi encontrada.')
  } else if (correspondenciasAlvo.length > 1) {
    console.log('ATENCAO: mais de uma correspondencia pelo telefone.')
  } else {
    console.log('Nao foi possivel confirmar a presenca pelo telefone informado.')
  }

  console.log('\n=== RESUMO ===')
  console.log(`Participantes: ${participantes.length}`)
  console.log(`Alunos identificados: ${encontrados.length}`)
  console.log(`Participantes sem telefone: ${semTelefone.length}`)
  console.log(`Telefones duplicados: ${ambiguos.length}`)
  console.log(`Alunos nao identificados: ${ausentes.length}`)

  console.log('\nAuditoria concluida. Nenhuma alteracao foi realizada.')
}

try {
  await auditar()
} catch (erro) {
  console.error('Erro na auditoria:', erro.message)
  process.exitCode = 1
} finally {
  wa.stop()
}
