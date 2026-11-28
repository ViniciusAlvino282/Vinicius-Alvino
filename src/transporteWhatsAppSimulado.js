import { createHash, timingSafeEqual } from 'node:crypto'
import { createServer } from 'node:http'

const uuid = /^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/
const jidGrupo = /^mg-int-[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}@g[.]us$/
const tokenValido = /^[a-f0-9]{64}$/

export function criarCredenciaisTransporte({ execucaoId, titularId, token, expiraEm, agora = Date.now }) {
  if (!uuid.test(execucaoId) || !uuid.test(titularId)) {
    throw new Error('Configuração de transporte inválida.')
  }
  let ativo
  const utilizados = new Set()
  const hash = valor => createHash('sha256').update(valor).digest()
  function rotacionar(valor, validade) {
    const instante = agora()
    if (!tokenValido.test(valor) || !Number.isSafeInteger(validade) || validade <= instante ||
        validade - instante > 15 * 60_000) throw new Error('Credencial de transporte inválida.')
    const digest = hash(valor)
    const chave = digest.toString('hex')
    if (utilizados.has(chave)) throw new Error('Credencial de transporte já utilizada.')
    utilizados.add(chave)
    ativo = { digest, validade }
  }
  rotacionar(token, expiraEm)
  return Object.freeze({
    execucaoId, titularId, rotacionar,
    revogar() { ativo = null },
    aceitar(cabecalho) {
      const valor = /^Bearer ([a-f0-9]{64})$/.exec(cabecalho ?? '')?.[1]
      return ativo && valor && agora() < ativo.validade && timingSafeEqual(ativo.digest, hash(valor)) ? ativo : null
    },
    vigente(credencial) { return credencial === ativo && agora() < credencial.validade }
  })
}

export function criarServidorWhatsAppSimulado({ autoridade, credenciais }) {
  const { execucaoId } = credenciais
  return createServer({ requestTimeout: 5000, headersTimeout: 5000 }, async (req, res) => {
    const responder = (status, resultado) => {
      res.writeHead(status, { 'content-type': 'application/json', 'cache-control': 'no-store' })
      res.end(JSON.stringify(resultado))
    }
    const credencial = credenciais.aceitar(req.headers.authorization)
    if (!credencial) return responder(401, null)
    if (req.method !== 'POST') return responder(405, null)
    if (req.headers['transfer-encoding'] || Number(req.headers['content-length'] ?? 0) !== 0) {
      return responder(400, null)
    }
    const [raiz, escopo, metodo, segmento, acao, ...extras] = (req.url ?? '').split('/')
    if (raiz !== '' || escopo !== execucaoId || extras.length) return responder(404, null)
    const id = segmento?.replace(/%40/g, '@')
    const consultar = metodo === 'consultar' && jidGrupo.test(id) && acao === undefined
    const simples = ['criar', 'observar', 'observarCriacao'].includes(metodo) && uuid.test(id) && acao === undefined
    const alterar = metodo === 'alterar' && uuid.test(id) && (acao === 'adicionar' || acao === 'remover')
    if (!consultar && !simples && !alterar) return responder(404, null)
    try {
      const resultado = await autoridade[metodo](execucaoId, id, acao)
      if (!credenciais.vigente(credencial)) return responder(401, null)
      responder(200, resultado ?? null)
    } catch {
      responder(credenciais.vigente(credencial) ? 502 : 401, null)
    }
  })
}

export function criarTransporteWhatsAppSimulado({ porta, token }) {
  if (!Number.isInteger(porta) || porta < 1 || porta > 65535 || !tokenValido.test(token)) {
    throw new Error('Configuração de transporte inválida.')
  }
  async function executar(execucao, metodo, id, acao) {
    const caminho = [execucao, metodo, id, ...(acao === undefined ? [] : [acao])]
    const resposta = await fetch(`http://127.0.0.1:${porta}/${caminho.map(encodeURIComponent).join('/')}`, {
      method: 'POST',
      headers: { authorization: `Bearer ${token}` },
      redirect: 'error',
      signal: AbortSignal.timeout(10000)
    })
    if (!resposta.ok) {
      await resposta.body?.cancel()
      throw new Error(`Transporte simulado recusado (HTTP ${resposta.status}).`)
    }
    return resposta.json()
  }
  return {
    criar: (execucao, id) => executar(execucao, 'criar', id),
    consultar: (execucao, jid) => executar(execucao, 'consultar', jid),
    alterar: (execucao, id, acao) => executar(execucao, 'alterar', id, acao),
    observar: (execucao, id) => executar(execucao, 'observar', id),
    observarCriacao: (execucao, id) => executar(execucao, 'observarCriacao', id)
  }
}
