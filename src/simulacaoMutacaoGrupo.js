
export function simularMutacaoGrupo(acao) {
  const operacao = { id: 'fixture-local', acao, aluno: 'participante-ficticio' }
  const participantes = new Set(acao === 'remover' ? [operacao.aluno] : [])
  const presenteAntes = participantes.has(operacao.aluno)
  if (operacao.acao === 'adicionar') participantes.add(operacao.aluno)
  else participantes.delete(operacao.aluno)

  console.log('[SIMULACAO] Fixture local processada.', {
    operacao: operacao.id,
    acao: operacao.acao,
    presenteAntes,
    presenteDepois: participantes.has(operacao.aluno)
  })
}
