import { CAPACIDADE_GRUPO_WHATSAPP, LIMITE_LOTE_WHATSAPP } from './limitesGrupoWhatsApp.js'

export function validarVagaNoGrupo(metadata, vagasReservadas = 0) {
  const total = Math.max(metadata.participants.length, metadata.size ?? 0)
  if (total + vagasReservadas >= CAPACIDADE_GRUPO_WHATSAPP) {
    const erro = new Error('Capacidade do grupo WhatsApp atingida.')
    erro.codigo = 'capacidade_grupo_whatsapp'
    throw erro
  }
}

export function idsLoteParticipantes(valor) {
  const ids = valor.split(',').map(id => id.trim().toLowerCase())
  if (new Set(ids).size !== ids.length ||
      ids.some(id => !/^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/.test(id))) {
    throw new Error('Informe IDs de operações distintos e válidos para o lote.')
  }
  return ids
}

export async function executarLotesParticipantes(ids, executar) {
  let falha
  for (let i = 0; i < ids.length; i += LIMITE_LOTE_WHATSAPP) {
    try {
      await executar(ids.slice(i, i + LIMITE_LOTE_WHATSAPP))
    } catch (erro) {
      falha ??= erro
    }
  }
  if (falha) throw falha
}

export function criarFilaMutacaoParticipantes(normalizarJid, { esperado } = {}) {
  const filas = new Map()

  async function enviar(grupo, acao, itens) {
    const { sock } = itens[0]
    const aptos = []
    try {
      if (esperado && itens.length !== esperado) throw new Error('Lote incompleto antes dos marcadores.')
      const metadata = acao === 'add' ? await sock.groupMetadata(grupo) : null
      if (acao === 'add' && (normalizarJid(metadata?.id) !== grupo || !Array.isArray(metadata?.participants))) {
        throw new Error('Metadados inválidos antes do lote de inclusão.')
      }
      const contagem = new Map()
      for (const { jid } of itens) contagem.set(jid, (contagem.get(jid) ?? 0) + 1)
      for (const item of itens) {
        try {
          if (item.sock !== sock) throw new Error('Socket alterado durante a preparação do lote.')
          if (contagem.get(item.jid) !== 1) throw new Error('Identidade repetida no lote.')
          if (metadata) validarVagaNoGrupo(metadata, aptos.length)
          await item.iniciar()
          aptos.push(item)
        } catch (erro) {
          item.reject(erro)
        }
      }
      const prontos = aptos.filter(item => {
        if (item.podeEnviar()) return true
        item.reject(new Error('Lease ou sessão indisponível após o marcador do lote.'))
        return false
      })
      if (esperado && prontos.length !== esperado) throw new Error('Lote incompleto após validação individual.')
      if (!prontos.length) return
      const retorno = await sock.groupParticipantsUpdate(grupo, prontos.map(item => item.jid), acao)
      for (const item of prontos) {
        const resultados = Array.isArray(retorno)
          ? retorno.filter(r => {
            const jid = normalizarJid(r?.jid)
            return jid && (jid === item.jid || jid === item.identificadorAlternativo)
          })
          : []
        if (resultados.length !== 1) item.reject(new Error('Resultado individual do lote indeterminado.'))
        else item.resolve(resultados)
      }
    } catch (erro) {
      for (const item of itens) item.reject(erro)
    }
  }

  return (sock, grupo, jid, acao, iniciar, podeEnviar, identificadorAlternativo) => new Promise((resolve, reject) => {
    const chave = grupo + ':' + acao
    let fila = filas.get(chave)
    if (!fila) {
      fila = []
      filas.set(chave, fila)
      const escoar = async () => {
        while (fila.length) await enviar(grupo, acao, fila.splice(0, LIMITE_LOTE_WHATSAPP))
        filas.delete(chave)
      }
      fila.timer = setTimeout(escoar, esperado ? 20000 : 15)
      fila.escoar = escoar
    }
    fila.push({ sock, jid, iniciar, podeEnviar, identificadorAlternativo, resolve, reject })
    if (esperado && fila.length === esperado) {
      clearTimeout(fila.timer)
      void fila.escoar()
    }
  })
}
