const uuid = /^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/
const jidGrupo = /^mg-int-[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}@g[.]us$/

export function criarAdaptadorWhatsAppSimulado({ execucaoId, conta, transporte, localizarEfeito, journal }) {
  if (!uuid.test(execucaoId ?? '') || !/^[1-9][0-9]{7,14}@s[.]whatsapp[.]net$/.test(conta ?? '')) {
    throw new Error('Execução ou conta simulada inválida.')
  }

  function validarOperacao(operacaoId) {
    if (!uuid.test(operacaoId ?? '')) throw new Error('Operação simulada inválida.')
  }

  async function recuperarEfeito(operacaoId) {
    validarOperacao(operacaoId)
    const local = await journal.ler(operacaoId)
    const efeito = await localizarEfeito(execucaoId, operacaoId)
    if (!efeito) {
      if (local) throw new Error('Efeito do journal indisponível no simulador.')
      return null
    }
    if (efeito.execucaoId !== execucaoId || efeito.operacaoId !== operacaoId ||
        efeito.conta !== conta || efeito.jid !== `mg-int-${operacaoId}@g.us`) {
      throw new Error('Efeito de criação incompatível.')
    }
    if (local && ['namespaceId', 'eventoId', 'jid', 'turmaId', 'conta', 'referencia', 'nome', 'recebidoEm']
      .some(campo => local[campo] !== efeito[campo])) {
      throw new Error('Journal divergente do efeito persistido.')
    }
    if (!local) await journal.gravar(efeito)
    return efeito
  }

  async function alterar(operacaoId, acao) {
    validarOperacao(operacaoId)
    return transporte.alterar(execucaoId, operacaoId, acao)
  }

  return {
    modo: 'INTEGRACAO',
    contaCriacao: () => conta,
    async criarGrupo(_nome, _participantes, { operacaoId, onMutationStart } = {}) {
      validarOperacao(operacaoId)
      onMutationStart?.()
      await transporte.criar(execucaoId, operacaoId)
      const efeito = await recuperarEfeito(operacaoId)
      if (!efeito) throw new Error('Efeito de criação indisponível.')
      return { id: efeito.jid, eventoId: efeito.eventoId }
    },
    async consultarGrupo(jid) {
      if (!jidGrupo.test(jid ?? '')) throw new Error('JID de grupo simulado inválido.')
      const grupo = await transporte.consultar(execucaoId, jid)
      if (grupo?.id !== jid || !Array.isArray(grupo.participants)) throw new Error('Grupo simulado indisponível.')
      return grupo
    },
    identificarAdministrador(metadata) {
      const participantes = metadata.participants.filter(p => p.phoneNumber === conta)
      if (participantes.length !== 1 || participantes[0].admin !== 'admin') return null
      return { jid: conta, papel: 'admin' }
    },
    recuperarEfeito,
    adicionarParticipante: operacaoId => alterar(operacaoId, 'adicionar'),
    removerParticipante: operacaoId => alterar(operacaoId, 'remover'),
    observar(operacaoId) {
      validarOperacao(operacaoId)
      return transporte.observar(execucaoId, operacaoId)
    }
  }
}
