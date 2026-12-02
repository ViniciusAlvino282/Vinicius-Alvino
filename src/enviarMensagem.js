// Envio controlado de uma mensagem para um grupo autorizado.

throw new Error('Ferramenta administrativa bloqueada ate homologacao e autorizacao especificas.')

const { createClient } = await import('@supabase/supabase-js')
const { createWhatsApp } = await import('./whatsapp.js')

const env = process.env
const GRUPO_ID = (env.WA_TEST_GROUP_ID || '').trim()
const MENSAGEM = (env.WA_TEST_MESSAGE || '').trim()

if (env.WA_TEST_CONFIRM !== 'SIM') {
  throw new Error(
    'Envio bloqueado. Defina WA_TEST_CONFIRM=SIM somente quando autorizar o teste.'
  )
}

if (!/^\d+@g\.us$/.test(GRUPO_ID)) {
  throw new Error('Informe um WA_TEST_GROUP_ID válido no formato JID do grupo.')
}

if (!MENSAGEM) {
  throw new Error('Informe a mensagem em WA_TEST_MESSAGE.')
}

if (!env.SUPABASE_URL || !env.SUPABASE_SECRET_KEY) {
  throw new Error('Configure as variáveis do Supabase no .env')
}

const supabase = createClient(
  env.SUPABASE_URL,
  env.SUPABASE_SECRET_KEY,
  { auth: { persistSession: false, autoRefreshToken: false } }
)

const wa = createWhatsApp()

async function enviarMensagem() {
  console.log('Verificando autorização...')

  const { data: grupo, error } = await supabase
    .from('grupos_whatsapp')
    .select('nome, whatsapp_group_id, autorizado, modo_operacao')
    .eq('whatsapp_group_id', GRUPO_ID)
    .maybeSingle()

  if (error) throw error
  if (!grupo) throw new Error('Grupo não cadastrado.')
  if (!grupo.autorizado) throw new Error('Grupo não autorizado.')
  if (grupo.modo_operacao !== 'operacao_controlada') {
    throw new Error('Grupo não está em operação controlada.')
  }

  console.log(`Grupo autorizado: ${grupo.nome}`)

  wa.start()
  await wa.waitOpen(120000)

  const grupos = await wa.socket().groupFetchAllParticipating()

  if (!grupos?.[GRUPO_ID]) {
    throw new Error('Grupo não encontrado no WhatsApp.')
  }

  console.log('Grupo localizado. Enviando mensagem...')

  const resultado = await wa.socket().sendMessage(GRUPO_ID, {
    text: MENSAGEM
  })

  if (!resultado?.key?.id) {
    throw new Error('Envio sem confirmação do identificador da mensagem.')
  }

  console.log('Mensagem enviada pelo WhatsApp.')
  console.log(`ID: ${resultado.key.id}`)
}

try {
  await enviarMensagem()
} catch (erro) {
  console.error('Erro:', erro.message)
  process.exitCode = 1
} finally {
  wa.stop()
}