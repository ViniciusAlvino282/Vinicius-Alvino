import { createHmac, randomUUID, timingSafeEqual } from 'node:crypto'
import { link, mkdir, open, readFile, realpath, lstat, unlink } from 'node:fs/promises'
import { isAbsolute, join, relative, sep } from 'node:path'

const uuid = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/
const referencia = /^[A-Za-z0-9_-]{1,128}$/
const fases = ['preparada', 'retorno_local']
const dentro = (base, alvo) => {
  const rel = relative(base, alvo)
  return rel === '' || (!isAbsolute(rel) && rel !== '..' && !rel.startsWith('..' + sep))
}
function validarId(id) {
  if (typeof id !== 'string' || !uuid.test(id)) throw new Error('Identificador invalido')
}
export async function criarJournalNotificacao({ diretorio, diretorioAuth, ambiente, chave, execucaoId = null }) {
  if (!isAbsolute(diretorio || '') || !isAbsolute(diretorioAuth || '') ||
      !['PRODUCAO', 'INTEGRACAO', 'SIMULACAO'].includes(ambiente) ||
      typeof chave !== 'string' || !/^[0-9a-f]{64}$/i.test(chave)) throw new Error('Configuracao invalida')
  if (ambiente === 'PRODUCAO') {
    if (execucaoId !== null) throw new Error('Escopo invalido')
  } else validarId(execucaoId)
  const raiz = await realpath(diretorio)
  const auth = await realpath(diretorioAuth)
  if (dentro(auth, raiz) || dentro(raiz, auth)) throw new Error('Journal sobreposto a autenticacao')
  const partes = ['notificacoes-v1', ambiente, ...(execucaoId ? [execucaoId] : [])]
  const pastas = [raiz]
  for (const parte of partes) {
    const atual = join(pastas.at(-1), parte)
    try { await mkdir(atual, { mode: 0o700 }) } catch (e) { if (e.code !== 'EEXIST') throw e }
    const st = await lstat(atual)
    if (!st.isDirectory() || st.isSymbolicLink() || await realpath(atual) !== atual) throw new Error('Diretorio inseguro')
    pastas.push(atual)
  }
  const pasta = pastas.at(-1)
  const assinar = texto => createHmac('sha256', Buffer.from(chave, 'hex')).update('magika:notificacao:v1\n').update(texto).digest()
  function caminho(id, fase) {
    validarId(id)
    if (!fases.includes(fase)) throw new Error('Fase invalida')
    return join(pasta, id + '.' + fase + '.json')
  }
  function normalizar({ tentativaId, notificacaoId, workerId, sessaoId, messageId, fase, observadoEm }) {
    for (const id of [tentativaId, notificacaoId, workerId, sessaoId]) validarId(id)
    if (!fases.includes(fase) || typeof messageId !== 'string' || !referencia.test(messageId) ||
      typeof observadoEm !== 'string' || !Number.isFinite(Date.parse(observadoEm)) ||
      new Date(observadoEm).toISOString() !== observadoEm) throw new Error('Registro invalido')
    return { versao: 1, ambiente, execucaoId, tentativaId, notificacaoId, workerId, sessaoId, messageId, fase, observadoEm }
  }
  async function lerEnvelope(id, fase) {
    const destino = caminho(id, fase)
    let envelope
    try {
      const st = await lstat(destino)
      if (!st.isFile() || st.isSymbolicLink() || st.size > 8192) throw new Error('Arquivo invalido')
      envelope = JSON.parse(await readFile(destino, 'utf8'))
    } catch (e) { if (e.code === 'ENOENT') return null; throw e }
    const { conteudo, assinatura } = envelope
    if (typeof conteudo !== 'string' || typeof assinatura !== 'string' || !/^[0-9a-f]{64}$/.test(assinatura) ||
        !timingSafeEqual(assinar(conteudo), Buffer.from(assinatura, 'hex'))) throw new Error('Integridade invalida')
    const registro = JSON.parse(conteudo)
    if (JSON.stringify(normalizar(registro)) !== conteudo || registro.tentativaId !== id || registro.fase !== fase)
      throw new Error('Escopo ou registro invalido')
    return { conteudo, assinatura, registro }
  }
  async function ler(id, fase) {
    return (await lerEnvelope(id, fase))?.registro ?? null
  }
  async function gravar(entrada) {
    const registro = normalizar(entrada)
    const destino = caminho(registro.tentativaId, registro.fase)
    if (registro.fase === 'retorno_local') {
      const anterior = await ler(registro.tentativaId, 'preparada')
      if (!anterior || ['notificacaoId','workerId','sessaoId','messageId'].some(k => anterior[k] !== registro[k]) ||
          registro.observadoEm < anterior.observadoEm) throw new Error('Correlacao invalida')
    }
    const conteudo = JSON.stringify(registro)
    const temporario = destino + '.' + randomUUID() + '.tmp'
    const arquivo = await open(temporario, 'wx', 0o600)
    try {
      try {
        await arquivo.writeFile(JSON.stringify({ conteudo, assinatura: assinar(conteudo).toString('hex') }))
        await arquivo.sync()
      } finally { await arquivo.close() }
      try { await link(temporario, destino) }
      catch (e) {
        if (e.code !== 'EEXIST') throw e
        if (JSON.stringify(await ler(registro.tentativaId, registro.fase)) !== conteudo)
          throw new Error('Registro divergente preservado')
      }
      if (process.platform !== 'win32') {
        for (const dir of [...pastas].reverse()) {
          const fd = await open(dir, 'r')
          try { await fd.sync() } finally { await fd.close() }
        }
      }
      return registro
    } finally { await unlink(temporario) }
  }
  return { gravar, ler, lerEnvelope }
}

// Usa um cliente autenticado de administrador. Repetir após falha RPC é seguro.
export async function recuperarEvidenciasJournalNotificacao({ journal, tentativaId, cliente }) {
  validarId(tentativaId)
  const resultados = []
  for (const fase of fases) {
    const envelope = await journal.lerEnvelope(tentativaId, fase)
    if (!envelope) {
      resultados.push({ fase, resultado: 'journal_ausente' })
      continue
    }
    const { data, error } = await cliente.rpc('crm_recuperar_evidencia_journal_notificacao', {
      p_tentativa_id: tentativaId,
      p_conteudo: envelope.conteudo,
      p_assinatura: envelope.assinatura
    })
    if (error) throw error
    resultados.push({ fase, ...data })
  }
  return resultados
}
