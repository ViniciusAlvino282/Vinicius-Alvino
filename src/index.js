import { createClient } from '@supabase/supabase-js'

const supabaseUrl = process.env.SUPABASE_URL
const supabaseKey = process.env.SUPABASE_SECRET_KEY
const limit = Number.parseInt(process.env.WORKER_LIMIT || '50', 10)
const mode = (process.env.WORKER_MODE || '').trim().toUpperCase()

if (!supabaseUrl || !supabaseKey || supabaseKey === 'COLE_SUA_CHAVE_AQUI') {
  console.error('Configure as credenciais no arquivo .env')
  process.exit(1)
}

if (!Number.isInteger(limit) || limit < 1 || limit > 100) {
  console.error('WORKER_LIMIT deve ser um numero entre 1 e 100.')
  process.exit(1)
}

if (!['SIMULACAO', 'PRODUCAO'].includes(mode)) {
  console.error('WORKER_MODE deve ser SIMULACAO ou PRODUCAO.')
  process.exit(1)
}

if (mode === 'PRODUCAO') {
  console.error('MODO PRODUCAO BLOQUEADO: o envio pelo WhatsApp ainda nao foi integrado.')
  process.exit(1)
}

const supabase = createClient(supabaseUrl, supabaseKey, {
  auth: {
    persistSession: false,
    autoRefreshToken: false
  }
})

async function main() {
  console.log(`WORKER DE NOTIFICACOES - MODO ${mode}`)

  const { data, error } = await supabase.rpc(
    'reivindicar_notificacoes',
    { p_limite: limit }
  )

  if (error) throw error

  console.log(`Notificacoes reivindicadas: ${data.length}`)

  for (const notificacao of data) {
    console.log('--------------------------------')
    console.log(`Aluno: ${notificacao.aluno_nome}`)
    console.log(`Telefone: ${notificacao.telefone}`)
    console.log(`Grupo: ${notificacao.grupo_nome}`)
    console.log(`Tipo: ${notificacao.tipo}`)
    console.log(`Tentativa: ${notificacao.tentativas}`)
    console.log(`Mensagem: ${notificacao.mensagem}`)

    const { data: resultado, error: erroFalha } = await supabase.rpc(
      'marcar_notificacao_com_falha',
      {
        p_notificacao_id: notificacao.notificacao_id,
        p_erro: 'SIMULACAO: envio nao executado. Nenhuma mensagem foi enviada.',
        p_aguardar_segundos: 300
      }
    )

    if (erroFalha) {
      console.error('Erro ao registrar resultado:', erroFalha.message)
      continue
    }

    if (!resultado) {
      console.error('Nao foi possivel atualizar o status da notificacao.')
      continue
    }

    console.log('Resultado: falha de simulacao registrada.')
    console.log('Nova tentativa agendada para daqui a 5 minutos.')
  }

  console.log('--------------------------------')
  console.log('Processamento simulado concluido.')
  console.log('Nenhuma mensagem foi enviada.')
}

main().catch(error => {
  console.error('Erro:', error.message)
  process.exitCode = 1
})
