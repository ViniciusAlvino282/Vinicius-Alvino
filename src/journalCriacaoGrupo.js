
import { createHmac, randomBytes, randomUUID, timingSafeEqual } from 'node:crypto'
import { link, mkdir, open, readFile, unlink } from 'node:fs/promises'
import { isAbsolute, join } from 'node:path'

const alfabeto = '0123456789ABCDEFGHJKMNPQRSTVWXYZ'
const uuid = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/
const jidGrupo = /^[0-9]+(?:-[0-9]+)?@g[.]us$/
const referenciaValida = /^[0-9A-HJKMNP-TV-Z]{16}$/

export function gerarReferenciaCriacao() {
  return Array.from(randomBytes(16), byte => alfabeto[byte & 31]).join('')
}

export function comporNomeCriacao(nome, referencia) {
  if (!referenciaValida.test(referencia) || !nome?.trim()) throw new Error('Nome ou referencia invalida.')
  const sufixo = ' [MG-' + referencia + ']'
  let comercial = ''
  // Orcamento conservador em bytes para evitar pressupor o limite do servidor.
  for (const { segment } of new Intl.Segmenter().segment(nome.trim())) {
    if (Buffer.byteLength(comercial + segment + sufixo) > 100) break
    comercial += segment
  }
  if (!comercial.trim()) throw new Error('Nome comercial nao cabe no orcamento de criacao.')
  return comercial.trimEnd() + sufixo
}

export function criarJournalCriacao({ diretorio, ambiente, chave, namespaceId, execucaoId }) {
  if (!isAbsolute(diretorio || '') || !['PRODUCAO', 'INTEGRACAO', 'SIMULACAO'].includes(ambiente) ||
      !/^[0-9a-f]{64}$/i.test(chave || '')) throw new Error('Configuracao do journal invalida.')
  const integrado = ambiente === 'INTEGRACAO'
  if (integrado && (!uuid.test(namespaceId ?? '') || !uuid.test(execucaoId ?? ''))) {
    throw new Error('Namespace e execução do journal inválidos.')
  }
  const pastas = integrado
    ? [join(diretorio, ambiente), join(diretorio, ambiente, namespaceId), join(diretorio, ambiente, namespaceId, execucaoId)]
    : [join(diretorio, ambiente)]
  const pasta = pastas.at(-1)
  const jidValido = (jid, operacaoId) => integrado ? jid === `mg-int-${operacaoId}@g.us` : jidGrupo.test(jid)
  const assinar = conteudo => createHmac('sha256', Buffer.from(chave, 'hex')).update(conteudo).digest()
  function caminho(id) {
    if (!uuid.test(id)) throw new Error('Operacao invalida.')
    return join(pasta, id + '.json')
  }
  async function ler(operacaoId) {
    let envelope
    try {
      envelope = JSON.parse(await readFile(caminho(operacaoId), 'utf8'))
    } catch (erro) {
      if (erro.code === 'ENOENT') return null
      throw erro
    }
    const { conteudo, assinatura } = envelope
    if (typeof conteudo !== 'string' || !/^[0-9a-f]{64}$/.test(assinatura ?? '') ||
        !timingSafeEqual(assinar(conteudo), Buffer.from(assinatura, 'hex'))) {
      throw new Error('Integridade do journal invalida.')
    }
    const registro = JSON.parse(conteudo)
    if (registro.versao !== (integrado ? 2 : 1) || registro.ambiente !== ambiente || registro.operacaoId !== operacaoId ||
        !uuid.test(registro.turmaId) || !referenciaValida.test(registro.referencia) ||
        !jidValido(registro.jid, operacaoId) || !Number.isFinite(Date.parse(registro.recebidoEm)) ||
        (integrado && (registro.namespaceId !== namespaceId || registro.execucaoId !== execucaoId ||
          !uuid.test(registro.eventoId ?? '')))) {
      throw new Error('Registro do journal invalido.')
    }
    return registro
  }
  async function gravar({ operacaoId, turmaId, referencia, conta, nome, jid, eventoId, recebidoEm }) {
    const destino = caminho(operacaoId)
    if (!uuid.test(turmaId) || !referenciaValida.test(referencia) || !jidValido(jid, operacaoId) ||
        !/^[0-9]+@(s[.]whatsapp[.]net|lid)$/.test(conta) ||
        !nome.endsWith(' [MG-' + referencia + ']') ||
        (integrado && (!uuid.test(eventoId ?? '') || !Number.isFinite(Date.parse(recebidoEm))))) {
      throw new Error('Retorno de criacao invalido.')
    }
    const conteudo = JSON.stringify({ versao: integrado ? 2 : 1, ambiente, operacaoId, turmaId, referencia,
      conta, nome, jid, recebidoEm: integrado ? recebidoEm : new Date().toISOString(),
      ...(integrado ? { namespaceId, execucaoId, eventoId } : {}) })
    for (const caminho of pastas) {
      try {
        await mkdir(caminho, { mode: 0o700 })
      } catch (erro) {
        if (erro.code !== 'EEXIST') throw erro
      }
    }
    const temporario = destino + '.' + randomUUID() + '.tmp'
    const arquivo = await open(temporario, 'wx', 0o600)
    try {
      try {
        await arquivo.writeFile(JSON.stringify({ conteudo, assinatura: assinar(conteudo).toString('hex') }))
        await arquivo.sync()
      } finally {
        await arquivo.close()
      }
      try {
        await link(temporario, destino)
      } catch (erro) {
        if (erro.code !== 'EEXIST') throw erro
        const anterior = await ler(operacaoId)
        if (anterior?.jid !== jid || anterior.conta !== conta || anterior.turmaId !== turmaId ||
            anterior.referencia !== referencia || anterior.nome !== nome ||
            (integrado && (anterior.eventoId !== eventoId || anterior.recebidoEm !== recebidoEm))) {
          throw new Error('Registro local divergente preservado.')
        }
      }
      if (process.platform !== 'win32') {
        for (const caminho of [...pastas].reverse().concat(diretorio)) {
          const dir = await open(caminho, 'r')
          try { await dir.sync() } finally { await dir.close() }
        }
      }
    } finally {
      await unlink(temporario)
    }
  }
  return { gravar, ler }
}
