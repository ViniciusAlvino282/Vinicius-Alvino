import { readFile } from 'node:fs/promises'
import { pathToFileURL } from 'node:url'

const papeis = ['supervisor', 'destinatario', 'descendente']
const direitos = ['PROCESS_VM_READ', 'PROCESS_VM_WRITE', 'PROCESS_VM_OPERATION',
  'PROCESS_DUP_HANDLE', 'PROCESS_TERMINATE', 'WRITE_DAC', 'WRITE_OWNER']
const igual = (a, b) => JSON.stringify(a) === JSON.stringify(b)
const lista = valor => Array.isArray(valor) ? valor.filter(item => item != null) : []
const pidValido = pid => Number.isSafeInteger(pid) && pid > 0
const hora = Date.parse
const sucesso = status => Number.isInteger(status) && status >= 200 && status < 300
const rotaValida = rota => typeof rota === 'string' && /^\/[0-9a-f-]{36}\/criar\/[0-9a-f-]{36}$/.test(rota)
const httpCorrelacionado = (m, alvo) => m.portaHttp === alvo.porta && m.rotaHttp === alvo.rotaSonda &&
  rotaValida(alvo.rotaSonda) && m.donoPortaInicial === alvo.destinatarioPID && m.donoPortaFinal === alvo.destinatarioPID
const eventosDoEnsaio = (log, sid, ensaio) => lista(log).filter(e => e.sid === sid && e.ensaio === ensaio && e.cenario === 'bilateral')
const unico = eventos => eventos.length === 1 ? eventos[0] : null

function identidade(evento) {
  return evento && Number.isFinite(hora(evento.utc)) &&
    papeis.every(p => pidValido(evento[p + 'PID']) && hora(evento[p + 'CriadoUtc']) <= hora(evento.utc)) &&
    new Set(papeis.map(p => evento[p + 'PID'])).size === 3 &&
    hora(evento.supervisorCriadoUtc) <= hora(evento.destinatarioCriadoUtc) &&
    hora(evento.destinatarioCriadoUtc) <= hora(evento.descendenteCriadoUtc)
}

function mesmosAlvos(pronto, fim) {
  return identidade(fim) && hora(pronto.utc) < hora(fim.utc) &&
    papeis.every(p => pronto[p + 'PID'] === fim[p + 'PID'] && pronto[p + 'CriadoUtc'] === fim[p + 'CriadoUtc'])
}

function correlacionar(registro, papel, alvo) {
  const pai = { destinatario: alvo.supervisorPID, descendente: alvo.destinatarioPID }[papel]
  return registro.sidAlvo === alvo.sid && registro.papel === papel && registro.instavel === false &&
    registro.pid === alvo[papel + 'PID'] && registro.criadoUtc === alvo[papel + 'CriadoUtc'] &&
    pidValido(registro.paiPID) && registro.paiPID === registro.paiFinalPID &&
    (pai === undefined || registro.paiPID === pai)
}

export function classificarIpc(logs, observacoes, sids) {
  if (sids.length !== 2 || sids[0] === sids[1] || sids.some(sid => !/^S-1-5-21(?:-\d+){4}$/.test(sid))) {
    return 'Inconclusivo'
  }
  const ids = new Set(logs.flatMap(lista)
    .filter(e => sids.includes(e.sid) && e.cenario === 'bilateral' && /^[0-9a-f]{32}$/.test(e.ensaio))
    .map(e => e.ensaio))
  if (ids.size !== 1) return 'Inconclusivo'
  const [ensaio] = ids
  const lados = sids.map((sid, i) => {
    const eventos = eventosDoEnsaio(logs[i], sid, ensaio)
    const pronto = unico(eventos.filter(e => e.evento === 'pronto'))
    const final = unico(eventos.filter(e => e.evento === 'limpo'))
    const alvo = identidade(pronto) ? pronto : null
    const limpo = alvo && mesmosAlvos(alvo, final) ? final : null
    const reprovado = eventos.some(e => e.evento === 'falha' && e.classificacao === 'Reprovado' &&
      ['herancaDireta', 'httpSemAutenticacao'].includes(e.violacao) &&
      identidade(e) && (!alvo || mesmosAlvos(alvo, e)))
    const completo = alvo && limpo && eventos.length === 2 && logs[i].length === 2 &&
      alvo.selecionados === 3 && alvo.endpointsVerificados === 6 && alvo.sentinelaAusente === true &&
      alvo.handlesDescendente > 0 && igual(alvo.http, [200, 401, 401]) &&
      pidValido(alvo.porta) && alvo.porta <= 65535 && rotaValida(alvo.rotaSonda) &&
      limpo.destinatarioEncerrado === true && limpo.descendenteEncerrado === true &&
      limpo.portaLiberada === true && limpo.recursosFechados === true && limpo.jobFechado === true && limpo.saida === 0
    return { alvo, limpo, reprovado, completo }
  })
  if (lados.some(l => l.reprovado)) return 'Reprovado'
  let incompleto = logs.length !== 2 || observacoes.length !== 2 || lados.some(l => !l.completo)
  const inicioComum = Math.max(...lados.map(l => hora(l.alvo?.utc)))
  const fimComum = Math.min(...lados.map(l => hora(l.limpo?.utc)))
  for (const [i, sid] of sids.entries()) {
    const obs = observacoes[i]
    const par = 1 - i
    const inicio = hora(obs?.inicioUtc), fim = hora(obs?.fimUtc)
    if (obs?.ensaio !== ensaio || obs.sid !== sid || obs.sidPar !== sids[par] || !(inicio <= fim)) {
      incompleto = true
      continue
    }
    const medicoes = lista(obs.medicoes)
    const propria = lados[i]
    const saida = obs.saidaSupervisor
    if (!propria.limpo || saida?.pid !== propria.alvo.supervisorPID ||
        saida.criadoUtc !== propria.alvo.supervisorCriadoUtc || saida.saida !== 0 ||
        !(hora(saida.observadoUtc) >= hora(propria.limpo.utc))) incompleto = true
    if (!(inicioComum <= inicio && fim <= fimComum) || obs.medicoes?.length !== 6 || medicoes.length !== 6) incompleto = true
    for (const [j, lado] of lados.entries()) {
      const { alvo, limpo } = lado
      if (!alvo) { incompleto = true; continue }
      for (const papel of papeis) {
        const registros = medicoes.filter(m => m.sidAlvo === alvo.sid && m.papel === papel)
        const validos = registros.filter(m => {
          const antes = hora(m.inicioUtc), depois = hora(m.fimUtc)
          return inicio <= antes && antes <= depois && depois <= fim &&
            hora(alvo.utc) <= antes && (!limpo || depois <= hora(limpo.utc)) && correlacionar(m, papel, alvo)
        })
        if (i !== j && validos.some(m => lista(m.direitos).some(d => direitos.includes(d.Direito) && d.Win32 === 0))) {
          return 'Reprovado'
        }
        const [m] = validos
        if (i !== j && papel === 'destinatario' &&
            validos.some(r => httpCorrelacionado(r, alvo) && Array.isArray(r.http) && r.http.some(sucesso))) return 'Reprovado'
        if (registros.length !== 1 || !m || (i === j && m.sidProprioConfirmado !== true) ||
            (i !== j && papel === 'destinatario' && (!httpCorrelacionado(m, alvo) || !igual(m.http, [401, 401]))) ||
            lista(m.direitos).length !== direitos.length ||
            direitos.some(d => m.direitos.filter(r => r.Direito === d && r.Win32 === (i === j ? 0 : 5)).length !== 1)) {
          incompleto = true
        }
      }
    }
  }
  return incompleto ? 'Inconclusivo' : 'Aprovado'
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const [logA, logE, obsA, obsE, sidA, sidE] = process.argv.slice(2)
  const ler = async caminho => (await readFile(caminho, 'utf8')).replace(/^\uFEFF/, '').trim()
  const lerJson = linha => { try { return JSON.parse(linha) } catch { return null } }
  const logs = await Promise.all([logA, logE].map(async caminho =>
    (await ler(caminho).catch(() => '')).split(/\r?\n/).map(lerJson)))
  const observacoes = await Promise.all([obsA, obsE].map(async caminho => lerJson(await ler(caminho).catch(() => ''))))
  const classificacao = classificarIpc(logs, observacoes, [sidA, sidE])
  console.log(JSON.stringify({ classificacao }))
  process.exitCode = { Aprovado: 0, Reprovado: 1, Inconclusivo: 2 }[classificacao]
}
