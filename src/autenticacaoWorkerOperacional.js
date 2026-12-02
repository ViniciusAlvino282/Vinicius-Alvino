const uuid = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i
const chavesPrivilegiadas = ['SUPABASE_SECRET_KEY', 'SUPABASE_SERVICE_ROLE_KEY', 'SERVICE_ROLE_KEY']

export async function autenticarWorkerOperacional(ambiente, finalidade, { recuperacao = false } = {}) {
  const { SUPABASE_URL, SUPABASE_PUBLISHABLE_KEY, WORKER_AUTH_EMAIL, WORKER_AUTH_PASSWORD,
    WORKER_OPERACIONAL_ID, WORKER_BOT_ID, WORKER_SESSAO_ID } = ambiente
  const vinculo = {
    p_worker_id: WORKER_OPERACIONAL_ID,
    p_bot_id: WORKER_BOT_ID,
    p_sessao_id: WORKER_SESSAO_ID,
    p_finalidade: finalidade
  }
  const destino = URL.canParse(SUPABASE_URL) ? new URL(SUPABASE_URL) : null
  const origemSegura = destino && !destino.username && !destino.password && destino.pathname === '/' &&
    !destino.search && !destino.hash && (destino.protocol === 'https:' ||
      (destino.protocol === 'http:' && ['localhost', '127.0.0.1'].includes(destino.hostname)))

  if (!origemSegura || !/^sb_publishable_[A-Za-z0-9_-]+$/.test(SUPABASE_PUBLISHABLE_KEY ?? '') ||
      chavesPrivilegiadas.some(nome => ambiente[nome]) || !WORKER_AUTH_EMAIL || !WORKER_AUTH_PASSWORD ||
      ![WORKER_OPERACIONAL_ID, WORKER_BOT_ID, WORKER_SESSAO_ID].every(valor => uuid.test(valor ?? ''))) {
    throw new Error('Configuracao de identidade operacional invalida.')
  }

  const { createClient } = await import('@supabase/supabase-js')
  const cliente = createClient(destino.origin, SUPABASE_PUBLISHABLE_KEY, {
    auth: { persistSession: false, autoRefreshToken: true, detectSessionInUrl: false }
  })
  try {
    const { data, error } = await cliente.auth.signInWithPassword({
      email: WORKER_AUTH_EMAIL, password: WORKER_AUTH_PASSWORD
    })
    if (error || !data?.session || !data?.user?.id) throw new Error('Sessao ausente.')
    if (!recuperacao) {
      const verificacao = await cliente.rpc('verificar_worker_operacional', vinculo)
      if (verificacao.error || verificacao.data !== true) throw new Error('Vinculo indisponivel.')
    }
    return cliente
  } catch {
    await cliente.auth.signOut({ scope: 'local' }).catch(() => {})
    await cliente.auth.stopAutoRefresh()
    throw new Error('Autenticacao operacional recusada.')
  }
}

export function clienteRpcWorkerOperacional(cliente, workerId) {
  return {
    auth: cliente.auth,
    rpc(nome, parametros) {
      if (nome.startsWith('consultar_') && nome.endsWith('_worker')) {
        return cliente.rpc(nome, parametros)
      }
      return cliente.rpc('executar_rpc_worker_operacional', {
        p_rpc: nome, p_dados: parametros, p_worker_id: workerId
      })
    }
  }
}

export async function encerrarClienteWorkerOperacional(cliente) {
  if (!cliente) return
  await cliente.auth.stopAutoRefresh()
  await cliente.auth.signOut({ scope: 'local' }).catch(() => {})
}