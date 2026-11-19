import { randomUUID } from 'node:crypto'

/** Simula somente o WhatsApp; não abre sessão nem importa Baileys. */
export function createSimulatedGroupCreationAdapter() {
  let grupoAtual = null
  return {
    async validarDisponibilidade() { return true },
    async criarGrupo(subject, participantes) {
      if (grupoAtual) throw new Error('Grupo já criado nesta execução.')
      if (!Array.isArray(participantes) || participantes.length !== 1) throw new Error('É exigido exatamente um participante inicial.')
      grupoAtual = {
        id: '120363' + Array.from(randomUUID().replaceAll('-', '').slice(0, 18), caractere => (parseInt(caractere, 16) % 10).toString()).join('') + '@g.us',
        subject,
        participants: participantes.map(id => ({ id }))
      }
      return { id: grupoAtual.id, subject: grupoAtual.subject }
    },
    async consultarGrupo(id) {
      if (!grupoAtual || grupoAtual.id !== id) throw new Error('Grupo não encontrado no adaptador simulado.')
      return structuredClone(grupoAtual)
    }
  }
}
