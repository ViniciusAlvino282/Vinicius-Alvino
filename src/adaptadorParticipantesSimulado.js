/**
 * Simula a interface do adaptador Baileys para inclusao/remocao.
 * A presenca simulada vive apenas nesta execucao; nunca consulta WhatsApp.
 */
export function createSimulatedGroupAdapter({ initialParticipants = [] } = {}) {
  const jid = valor => {
    const telefone = String(valor || '').split('@')[0].replace(/\D/g, '')
    if (!telefone || telefone.length < 10 || telefone.length > 15) throw new Error('Telefone de teste invalido.')
    return (telefone.length <= 11 ? '55' + telefone : telefone) + '@s.whatsapp.net'
  }
  const presentes = new Set(initialParticipants.map(jid))
  return {
    async consultarGrupo(groupJid, telefone) {
      if (!groupJid?.endsWith('@g.us')) throw new Error('Grupo de teste invalido.')
      const alvo = jid(telefone)
      const presente = presentes.has(alvo)
      return {
        statusIdentificacao: presente ? 'inequivoca' : 'ausente',
        encontrados: presente ? [{ id: alvo }] : [],
        alvoAindaPresente: presente,
        participanteJid: presente ? alvo : null,
        botAdministrador: true,
        quantidade: presentes.size,
        participantesSemTelefone: 0,
        identificacaoAmbigua: false,
        conflitoIdentificacao: false
      }
    },
    async adicionarParticipante(groupJid, participantId, { onMutationStart } = {}) {
      if (!groupJid?.endsWith('@g.us')) throw new Error('Grupo de teste invalido.')
      const alvo = jid(participantId)
      await onMutationStart?.()
      presentes.add(alvo)
      return [{ jid: alvo, status: 200 }]
    },
    async removerParticipante(groupJid, participantId, { onMutationStart } = {}) {
      if (!groupJid?.endsWith('@g.us')) throw new Error('Grupo de teste invalido.')
      const alvo = jid(participantId)
      await onMutationStart?.()
      presentes.delete(alvo)
      return [{ jid: alvo, status: 200 }]
    }
  }
}
