
import { pathToFileURL } from 'node:url'

const uuid = /^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/i
const acoes = new Map([
  ['verificar', { rpc: 'verificar_execucao_integracao', campos: [] }],
  ['criar', { rpc: 'criar_execucao_integracao', campos: ['p_nome'] }],
  ['autorizar', { rpc: 'autorizar_executor_integracao', campos: ['p_usuario_id', 'p_valida_ate'] }],
  ['revogar', { rpc: 'revogar_executor_integracao', campos: ['p_usuario_id', 'p_motivo'] }],
  ['encerrar', { rpc: 'solicitar_encerramento_integracao', campos: [] }],
  ['provisionar', { rpc: 'provisionar_fixture_integracao', campos: [] }],
  ['previsualizar-limpeza', { rpc: 'previsualizar_limpeza_integracao', campos: [] }],
  ['limpar-fixture', { rpc: 'limpar_fixture_integracao', campos: [] }]
])

function prepararComando(argumentos) {
  const [acao, execucao, ...valores] = argumentos
  const comando = acoes.get(acao)
  if (!comando || !uuid.test(execucao ?? '') || valores.length !== comando.campos.length ||
      (comando.campos.includes('p_usuario_id') && !uuid.test(valores[0])) ||
      (acao === 'autorizar' && !Number.isFinite(Date.parse(valores[1])))) {
    throw new Error('Acao ou parametros de controle invalidos.')
  }

  return {
    rpc: comando.rpc,
    parametros: { p_execucao_id: execucao, ...Object.fromEntries(comando.campos.map((c, i) => [c, valores[i]])) }
  }
}

function prepararIdentidade(ambiente) {
  if (ambiente.INTEGRACAO_CONFIRMADA !== 'SIM' || ambiente.SUPABASE_SECRET_KEY ||
      ambiente.SUPABASE_SERVICE_ROLE_KEY || ambiente.SUPABASE_INTEGRACAO_SECRET_KEY ||
      ambiente.SERVICE_ROLE_KEY) {
    throw new Error('Controle exige confirmacao e ambiente sem credencial privilegiada.')
  }
  const origem = ambiente.INTEGRACAO_ORIGEM_AUTORIZADA
  if (!/^http:\/\/(?:localhost|127\.0\.0\.1)(?::[1-9][0-9]{0,4})?$/.test(origem ?? '')) {
    throw new Error('Origem autorizada de integracao ausente ou invalida.')
  }

  let url
  try { url = new URL(origem) } catch {
    throw new Error('Origem autorizada de integracao invalida.')
  }
  const conexao = ambiente.SUPABASE_URL
  if (url.origin !== origem || (conexao !== origem && conexao !== url.href)) {
    throw new Error('Projeto Supabase fora do escopo autorizado.')
  }
  const chave = ambiente.SUPABASE_PUBLISHABLE_KEY
  const email = ambiente.INTEGRACAO_AUTH_EMAIL
  const password = ambiente.INTEGRACAO_AUTH_PASSWORD
  if (!/^sb_publishable_[A-Za-z0-9_-]+$/.test(chave ?? '') || !email || !password) {
    throw new Error('Identidade dedicada ou chave publica ausente.')
  }
  return { url: url.origin, chave, email, password }
}

export async function comClienteIntegracao(ambiente, operacao, carregarCliente = async () =>
  (await import('@supabase/supabase-js')).createClient) {
  const config = prepararIdentidade(ambiente)
  const createClient = await carregarCliente()
  const cliente = createClient(config.url, config.chave, {
    auth: { persistSession: false, autoRefreshToken: false, detectSessionInUrl: false }
  })
  try {
    const { data, error } = await cliente.auth.signInWithPassword({ email: config.email, password: config.password })
    if (error || !data?.session || !data?.user?.id) throw new Error('Autenticacao de integracao recusada.')
    return await operacao(cliente)
  } finally {
    await cliente.auth.signOut({ scope: 'local' }).catch(() => {})
  }
}

export async function executarControleIntegracao(argumentos, ambiente, carregarCliente) {
  const comando = prepararComando(argumentos)
  return comClienteIntegracao(ambiente, async cliente => {
    const r = await cliente.rpc(comando.rpc, comando.parametros)
    if (r.error) throw new Error('Controle recusado pelo banco.')
    return r.data
  }, carregarCliente)
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  executarControleIntegracao(process.argv.slice(2), process.env).then(
    resultado => { console.log(JSON.stringify({ resultado })) },
    () => { console.error('Controle de integracao nao concluido.'); process.exitCode = 1 }
  )
}
