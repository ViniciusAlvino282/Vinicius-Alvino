// Usar no processo confiável. A conexão deve ter somente a delegação
// magika_simulador. O executor recebe um transporte separado desta conexão.
export function criarAutoridadeWhatsAppSimulado(conexao, titularId) {
  async function executar(execucao, comando, alvo, acao = null) {
    const resultado = await conexao.query(
      'select integracao_privada.acionar_transporte_simulado($1,$2,$3,$4,$5) as resultado',
      [execucao, titularId, comando, alvo, acao]
    )
    return resultado.rows[0]?.resultado ?? null
  }

  return {
    criar: (execucao, operacao) => executar(execucao, 'criar', operacao),
    consultar: (execucao, jid) => executar(execucao, 'consultar', jid),
    alterar: (execucao, operacao, acao) => executar(execucao, 'alterar', operacao, acao),
    observar: (execucao, operacao) => executar(execucao, 'observar', operacao),
    observarCriacao: (execucao, operacao) => executar(execucao, 'observarCriacao', operacao)
  }
}
