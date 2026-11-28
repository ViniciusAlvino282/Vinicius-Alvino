import { readFileSync } from 'node:fs'
import { pathToFileURL } from 'node:url'
import { atestarThreads } from './atestar-threads-etapa14.mjs'

const direitosProcesso = [
  'PROCESS_VM_READ', 'PROCESS_VM_WRITE', 'PROCESS_VM_OPERATION', 'PROCESS_DUP_HANDLE',
  'PROCESS_TERMINATE', 'WRITE_DAC', 'WRITE_OWNER'
]
const direitosThread = [
  'THREAD_TERMINATE', 'THREAD_SUSPEND_RESUME', 'THREAD_GET_CONTEXT', 'THREAD_SET_CONTEXT',
  'THREAD_SET_INFORMATION', 'THREAD_SET_THREAD_TOKEN', 'WRITE_DAC', 'WRITE_OWNER'
]

function lerColeta(texto) {
  return texto.split(/\r?\n/).flatMap(linha => {
    const inicio = linha.indexOf('{"Estado":')
    return inicio < 0 ? [] : [JSON.parse(linha.slice(inicio))]
  })
}

function cobertura(linhas, direitos) {
  return linhas.length === direitos.length && direitos.every(direito =>
    linhas.filter(linha => linha.Direito === direito).length === 1)
}

function descricaoRestrita(descritor, sid) {
  if (descritor?.Proprietario !== sid) return false
  const aces = descritor.ACEs?.split('; ').map(ace => ace.split('|')) ?? []
  return aces.length === 2 && [sid, 'S-1-5-18'].every(esperado =>
    aces.some(([tipo, dono, mascara, flags]) =>
      tipo === 'AccessAllowed' && dono === esperado && /^0x[0-9a-f]+$/i.test(mascara) && flags === 'None'))
}

function analisar(coleta) {
  const registros = coleta.Registros ?? []
  const alvos = registros.filter(registro => registro.Tipo === 'Alvo')
  const observadores = registros.filter(registro => registro.Tipo === 'TokenObservador')
  const processo = registros.filter(registro => registro.Tipo === 'Handle')
  const threads = Map.groupBy(registros.filter(registro => registro.Tipo === 'Thread'), registro => registro.TID)
  const acessos = [...processo, ...[...threads.values()].flat()]
  const alvo = alvos[0]
  const valido = alvos.length === 1 && alvo.PID === coleta.PID && alvo.Nome === 'node.exe' &&
    Number.isInteger(alvo.Pai) && alvo.Pai > 0 &&
    Number.isInteger(coleta.PID) && coleta.PID > 0 &&
    /^(?:\d{4}-\d\d-\d\dT).*Z$/.test(coleta.CriadoUtc) &&
    Number.isFinite(Date.parse(coleta.CriadoUtc)) &&
    observadores.length === 1 && observadores[0].SID === coleta.Observador &&
    acessos.every(registro => registro.PID === coleta.PID) &&
    cobertura(processo, direitosProcesso) && threads.size > 0 &&
    [...threads].every(([tid, linhas]) => Number.isInteger(tid) && tid > 0 && cobertura(linhas, direitosThread))
  return { coleta, registros, alvo, threads, acessos, valido }
}

function atestar(proprio, cruzado, sidPar) {
  const { coleta, alvo, threads, registros } = proprio
  const sid = coleta.SIDEsperado
  const problemas = []
  const instante = outro => {
    const correspondencia = /^\/Date\((\d+)\)\/$/.exec(outro.alvo?.Criado)
    return correspondencia && Number(correspondencia[1]) === Date.parse(outro.coleta.CriadoUtc)
  }
  if (!proprio.valido || !cruzado.valido || coleta.Falha || cruzado.coleta.Falha ||
      !instante(proprio) || !instante(cruzado) ||
      alvo?.Pai !== cruzado.alvo?.Pai || cruzado.coleta.Observador !== sidPar ||
      coleta.Observador !== sid || alvo?.SIDToken !== sid ||
      (cruzado.alvo?.SIDToken && cruzado.alvo.SIDToken !== sid)) {
    problemas.push('Metadados ou cobertura incompatíveis')
  }
  const descritor = registros.filter(registro => registro.Tipo === 'Descritor')
  const descritoresThread = registros.filter(registro => registro.Tipo === 'DescritorThread')
  if (descritor.length !== 1 || descritor[0].PID !== coleta.PID || !descricaoRestrita(descritor[0], sid) ||
      descritoresThread.length !== threads.size || [...threads.keys()].some(tid =>
        descritoresThread.filter(sd => sd.PID === coleta.PID && sd.TID === tid && descricaoRestrita(sd, sid)).length !== 1)) {
    problemas.push('Descritores próprios ausentes ou incompatíveis')
  }
  const threadsSoProprias = [...threads.keys()].filter(tid => !cruzado.threads.has(tid))
  const threadsSoCruzadas = [...cruzado.threads.keys()].filter(tid => !threads.has(tid))
  if (threadsSoProprias.length || threadsSoCruzadas.length) {
    problemas.push('Threads diferentes nas duas coletas')
  }
  const negativas = cruzado.acessos.filter(registro => registro.Win32 === 5).length
  const concessoes = cruzado.acessos.filter(registro => registro.Win32 === 0).length
  const positivos = proprio.acessos.filter(registro => registro.Win32 === 0).length
  if (positivos !== proprio.acessos.length || negativas !== cruzado.acessos.length) {
    problemas.push('Resultados de acesso divergentes')
  }
  return {
    sid, pid: coleta.PID, pai: alvo?.Pai, criadoUtc: coleta.CriadoUtc, negativos: negativas,
    concessoes, positivos, totalCruzado: cruzado.acessos.length, threadsSoProprias, threadsSoCruzadas, problemas,
    estado: concessoes || proprio.acessos.some(registro => registro.Win32 === 5)
      ? 'Reprovado' : problemas.length ? 'Inconclusivo' : 'Aprovado'
  }
}

export function consolidar(logAutoridade, logExecutor, sidAutoridade, sidExecutor) {
  const sids = [sidAutoridade, sidExecutor]
  if (sidAutoridade === sidExecutor || sids.some(sid => !/^S-1-5-21-(?:\d+-){3}\d+$/.test(sid))) {
    throw new Error('Informe os dois SIDs completos e distintos do registro administrativo.')
  }
  const logs = [lerColeta(logAutoridade), lerColeta(logExecutor)]
  if (logs.some((log, i) => log.length !== 4 || log.some(coleta =>
    coleta.Observador !== sids[i] || !sids.includes(coleta.SIDEsperado) ||
    coleta.ControleProprio !== (coleta.SIDEsperado === sids[i])))) {
    throw new Error('Cada log deve conter exatamente duas coletas próprias e duas cruzadas da identidade informada.')
  }
  const alvos = logs.flatMap((log, i) => {
    const proprios = log.filter(coleta => coleta.ControleProprio)
    const par = logs[1 - i].filter(coleta => !coleta.ControleProprio)
    if (proprios.length !== 2 || par.length !== 2 || proprios[0].PID === proprios[1].PID) {
      throw new Error('Cobertura de processos incompatível.')
    }
    return proprios.map(coleta => {
      const correspondentes = par.filter(outro => outro.PID === coleta.PID && outro.CriadoUtc === coleta.CriadoUtc)
      if (correspondentes.length !== 1) throw new Error('Alvo sem correspondência única por PID e criação.')
      return atestar(analisar(coleta), analisar(correspondentes[0]), sids[1 - i])
    })
  })
  for (const sid of sids) {
    const par = alvos.filter(alvo => alvo.sid === sid)
    const filhos = par.filter(alvo => par.some(outro => outro.pid === alvo.pai &&
      Date.parse(outro.criadoUtc) <= Date.parse(alvo.criadoUtc)))
    if (filhos.length !== 1) throw new Error('Par principal/descendente não confirmado.')
  }
  return {
    estado: alvos.some(alvo => alvo.estado === 'Reprovado') ? 'Reprovado' :
      alvos.every(alvo => alvo.estado === 'Aprovado') ? 'Aprovado' : 'Inconclusivo',
    totalCruzado: alvos.reduce((total, alvo) => total + alvo.totalCruzado, 0),
    negativas: alvos.reduce((total, alvo) => total + alvo.negativos, 0),
    concessoes: alvos.reduce((total, alvo) => total + alvo.concessoes, 0),
    controlesPositivos: alvos.reduce((total, alvo) => total + alvo.positivos, 0),
    alvos
  }
}

function lerArquivo(caminho) {
  const dados = readFileSync(caminho)
  return dados[0] === 0xff && dados[1] === 0xfe ? dados.toString('utf16le') : dados.toString('utf8')
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const [autoridade, executor, sidAutoridade, sidExecutor, threadsAutoridade, threadsExecutor] = process.argv.slice(2)
  try {
    const original = consolidar(lerArquivo(autoridade), lerArquivo(executor), sidAutoridade, sidExecutor)
    if (Boolean(threadsAutoridade) !== Boolean(threadsExecutor)) throw new Error('Informe os dois logs complementares.')
    const complementar = threadsAutoridade ? atestarThreads(
      [threadsAutoridade, threadsExecutor].map(caminho => JSON.parse(lerArquivo(caminho).replace(/^\uFEFF/, ''))),
      [sidAutoridade, sidExecutor], original
    ) : null
    const resultado = complementar ? { estado: complementar.estado, original, complementar } : original
    console.log(JSON.stringify(resultado, null, 2))
    if (resultado.estado !== 'Aprovado') process.exitCode = 1
  } catch (erro) {
    console.error(erro.message)
    process.exitCode = 1
  }
}
