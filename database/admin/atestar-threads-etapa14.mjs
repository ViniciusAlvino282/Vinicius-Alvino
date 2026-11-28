const direitos = [
  'THREAD_TERMINATE', 'THREAD_SUSPEND_RESUME', 'THREAD_GET_CONTEXT', 'THREAD_SET_CONTEXT',
  'THREAD_SET_INFORMATION', 'THREAD_SET_THREAD_TOKEN', 'WRITE_DAC', 'WRITE_OWNER'
]

const identidade = thread => `${thread.TID}/${thread.Criacao}`
const mesmaLista = (a, b) => a.length === b.length && b.every(item => a.includes(item))
const instante = valor => typeof valor === 'string' && /Z$/.test(valor) && Number.isFinite(Date.parse(valor))

export function atestarThreads(logs, sids, original) {
  const problemas = []
  const concessoes = []
  let controles = 0
  let negativas = 0
  const alvos = logs.flatMap((log, i) => {
    const m = log.Manifesto
    if (log.Observador !== sids[i] || m?.SID !== sids[i] || m?.HerancaMarcador !== 'Ausente' || !m?.Filho) {
      throw new Error('Manifesto complementar incompatível.')
    }
    return [{ ...m, sid: sids[i], inicial: m.TID }, { ...m.Filho, sid: sids[i], pai: m.PID }]
  })
  if (!/^[a-f0-9]{32}$/.test(logs[0].Ensaio) || logs[0].Ensaio !== logs[1].Ensaio ||
      new Set(alvos.map(alvo => alvo.PID)).size !== 4 || alvos.some(alvo =>
        !Number.isInteger(alvo.PID) || alvo.PID <= 0 || !instante(alvo.CriadoUtc) ||
        original.alvos.some(antigo => antigo.pid === alvo.PID && antigo.criadoUtc === alvo.CriadoUtc))) {
    throw new Error('Ensaio ou identidade dos novos processos incompatível.')
  }
  const inicio = Math.min(...logs.map(log => Date.parse(log.Inicio)))
  const fim = Math.max(...logs.map(log => Date.parse(log.Fim)))
  // The barrier brackets both probing intervals; individual handle opens need not overlap.
  for (const log of logs) {
    if (!instante(log.Inicio) || !instante(log.Fim) || log.Inicio > log.Fim ||
        !Number.isFinite(inicio + fim) || log.Antes?.length !== 4 || log.Depois?.length !== 4) {
      problemas.push('Janela ou enumerações incompletas')
    }
    if (log.Resultados.some(linha => !alvos.some(alvo => alvo.PID === linha.PID))) {
      problemas.push('Resultado sem processo correspondente')
    }
  }
  const comparacaoCim = []
  for (const alvo of alvos) {
    const quadros = logs.flatMap(log => [log.Antes, log.Depois].map(fase => {
      const itens = fase.filter(item => item.PID === alvo.PID)
      return itens.length === 1 ? itens[0] : undefined
    }))
    const pai = quadros[0]?.Pai
    const nativas = quadros[0]?.Threads?.map(identidade) ?? []
    for (const [i, quadro] of quadros.entries()) {
      const proprio = logs[Math.floor(i / 2)].Observador === alvo.sid
      const threads = quadro?.Threads ?? []
      if (!quadro || quadro.CriadoUtc !== alvo.CriadoUtc || quadro.Pai !== pai ||
          !Number.isInteger(pai) || pai <= 0 || (alvo.pai && pai !== alvo.pai) ||
          (proprio ? quadro.SID !== alvo.sid : quadro.SID && quadro.SID !== alvo.sid) ||
          !instante(quadro.UTC) || (i % 2 === 0 ? Date.parse(quadro.UTC) > inicio : Date.parse(quadro.UTC) < fim) ||
          !threads.length || new Set(threads.map(thread => thread.TID)).size !== threads.length ||
          threads.some(thread => !Number.isInteger(thread.TID) || thread.TID <= 0 ||
            !instante(thread.Criacao) || Date.parse(thread.Criacao) < Date.parse(alvo.CriadoUtc)) ||
          !mesmaLista(nativas, threads.map(identidade)) ||
          (alvo.inicial && !threads.some(thread => thread.TID === alvo.inicial))) {
        problemas.push(`PID ${alvo.PID}: identidade, tempo ou conjunto de threads divergente`)
      }
      if (quadro) {
        const soNativas = threads.map(thread => thread.TID).filter(tid => !quadro.CIM?.includes(tid))
        const soCim = (quadro.CIM ?? []).filter(tid => !threads.some(thread => thread.TID === tid))
        comparacaoCim.push({ pid: alvo.PID, proprio, fase: i % 2 === 0 ? 'Antes' : 'Depois',
          soNativas, soCim, erro: quadro.ErroCIM })
      }
    }
    for (const log of logs) {
      const proprio = log.Observador === alvo.sid
      const linhas = log.Resultados.filter(linha => linha.PID === alvo.PID)
      const esperadas = new Set(nativas.flatMap(thread => direitos.map(direito => `${thread}/${direito}`)))
      for (const linha of linhas) {
        if (!esperadas.delete(`${identidade(linha)}/${linha.Direito}`)) {
          problemas.push(`PID ${alvo.PID}: registro duplicado ou fora da enumeração`)
        }
        if (!proprio && linha.Win32 === 0) concessoes.push(linha)
        else if (proprio && linha.Win32 === 0) controles++
        else if (!proprio && linha.Win32 === 5) negativas++
        else problemas.push(`PID ${alvo.PID}: Win32 inesperado`)
      }
      if (esperadas.size) problemas.push(`PID ${alvo.PID}: direitos sem cobertura`)
    }
  }
  const originalElegivel = original.estado !== 'Reprovado' && original.alvos.every(alvo =>
    alvo.problemas.every(problema => problema === 'Threads diferentes nas duas coletas'))
  const estado = concessoes.length || original.estado === 'Reprovado' ? 'Reprovado' :
    !originalElegivel || problemas.length ? 'Inconclusivo' : 'Aprovado'
  return { estado, controles, negativas, concessoes, problemas: [...new Set(problemas)], comparacaoCim }
}
