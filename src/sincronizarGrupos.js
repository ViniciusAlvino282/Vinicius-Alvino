
// Sincroniza os grupos já cadastrados no Supabase com o WhatsApp.
// SOMENTE LEITURA no WhatsApp: não envia mensagens nem altera participantes.
// Grupos desconhecidos são apenas apresentados no terminal.
//
// Uso: npm run sincronizar-grupos

throw new Error('Ferramenta administrativa bloqueada ate homologacao e autorizacao especificas.')

const { createClient } = await import('@supabase/supabase-js')
const { createWhatsApp } = await import('./whatsapp.js')

const env = process.env
const supabaseUrl = env.SUPABASE_URL
const supabaseKey = env.SUPABASE_SECRET_KEY

if (!supabaseUrl || !supabaseKey || supabaseKey === 'COLE_SUA_CHAVE_AQUI') {
  console.error('Configure SUPABASE_URL e SUPABASE_SECRET_KEY no .env')
  process.exit(1)
}

const supabase = createClient(supabaseUrl, supabaseKey, {
  auth: { persistSession: false, autoRefreshToken: false }
})

const wa = createWhatsApp({
  onLoggedOut: () => {
    console.error('Sessao encerrada. Reautentique com npm run conectar.')
    process.exit(1)
  }
})

async function sincronizar() {
  console.log('Iniciando sincronizacao dos grupos...')

  wa.start()
  await wa.waitOpen(120000)

  console.log('WhatsApp conectado. Consultando grupos...')

  // A consulta precisa ser concluída com sucesso antes de atualizar
  // qualquer disponibilidade no banco.
  const todos = await wa.socket().groupFetchAllParticipating()
  const gruposWhatsApp = Object.values(todos ?? {})

  console.log(`Grupos encontrados no WhatsApp: ${gruposWhatsApp.length}`)

  // Protege os registros contra uma consulta vazia ou inesperada.
  if (gruposWhatsApp.length === 0) {
    throw new Error(
      'Nenhum grupo retornado pelo WhatsApp. Sincronizacao cancelada para proteger os registros.'
    )
  }

  const gruposPorId = new Map(
    gruposWhatsApp.map(grupo => [grupo.id, grupo])
  )

  // Busca somente os grupos que já possuem um ID WhatsApp cadastrado.
  const { data: cadastrados, error: erroConsulta } = await supabase
    .from('grupos_whatsapp')
    .select('id, nome, whatsapp_group_id')
    .not('whatsapp_group_id', 'is', null)

  if (erroConsulta) throw erroConsulta

  const agora = new Date().toISOString()
  let encontrados = 0
  let indisponiveis = 0

  // Atualiza exclusivamente os registros previamente cadastrados.
  for (const registro of cadastrados ?? []) {
    const grupo = gruposPorId.get(registro.whatsapp_group_id)

    const atualizacao = {
      disponivel_no_whatsapp: Boolean(grupo),
      ultima_verificacao_em: agora,
      updated_at: agora
    }

    if (grupo) {
      // O nome acompanha o nome atual do grupo no WhatsApp.
      if (grupo.subject) atualizacao.nome = grupo.subject
      encontrados++
    } else {
      indisponiveis++
    }

    const { error } = await supabase
      .from('grupos_whatsapp')
      .update(atualizacao)
      .eq('id', registro.id)

    if (error) {
      throw new Error(
        `Falha ao atualizar o grupo ${registro.nome}: ${error.message}`
      )
    }

    console.log(
      `${grupo ? '[ENCONTRADO]' : '[INDISPONIVEL]'} ${grupo?.subject || registro.nome} [${registro.whatsapp_group_id}]`
    )
  }

  // Grupos que ainda não foram cadastrados são apenas informativos.
  const idsCadastrados = new Set(
    (cadastrados ?? []).map(registro => registro.whatsapp_group_id)
  )

  const desconhecidos = gruposWhatsApp.filter(
    grupo => !idsCadastrados.has(grupo.id)
  )

  console.log('\n=== GRUPOS NAO CADASTRADOS ===')

  if (!desconhecidos.length) {
    console.log('Nenhum grupo desconhecido encontrado.')
  } else {
    for (const grupo of desconhecidos) {
      console.log(`${grupo.subject} [${grupo.id}]`)
    }
  }

  console.log('\n=== RESUMO ===')
  console.log(`Cadastrados encontrados: ${encontrados}`)
  console.log(`Cadastrados indisponiveis: ${indisponiveis}`)
  console.log(`Nao cadastrados: ${desconhecidos.length}`)
  console.log('Sincronizacao concluida.')
}

try {
  await sincronizar()
} catch (erro) {
  console.error('Erro na sincronizacao:', erro.message)
  process.exitCode = 1
} finally {
  wa.stop()
}
