import { appendFileSync, readFileSync, writeFileSync } from 'node:fs'
import { join } from 'node:path'
import { pathToFileURL } from 'node:url'

const workflow = new URL('../../.github/workflows/homologacao-catalogo-etapa15.yml', import.meta.url)
export const modosCatalogo = readFileSync(workflow, 'utf8')
  .match(/^\s+modo: \[([^\r\n\]]+)\]/m)[1].split(',').map(modo => modo.trim())

export async function consolidarCatalogo({ sha, tentativa, matriz, pasta, jobsDaTentativa }) {
  if (!/^[0-9a-f]{40}$/.test(sha) || !Number.isSafeInteger(tentativa) || tentativa < 1) {
    throw new Error('Identidade da execução inválida.')
  }
  const ultimosJobs = new Map()
  for (let numero = tentativa; numero >= 1 && ultimosJobs.size < modosCatalogo.length; numero--) {
    const jobs = await jobsDaTentativa(numero)
    if (numero === tentativa && !jobs.some(job => job.name === 'consolidar' && job.head_sha === sha)) {
      throw new Error('A API não confirmou a tentativa atual do consolidador.')
    }
    const vistos = new Set()
    for (const job of jobs) {
      const modo = /^catalogo \(([^)]+)\)$/.exec(job.name)?.[1]
      if (!modosCatalogo.includes(modo)) continue
      if (vistos.has(modo) || job.head_sha !== sha) throw new Error('Identidade do job da matriz inválida.')
      vistos.add(modo)
      if (!ultimosJobs.has(modo)) ultimosJobs.set(modo, { numero, conclusao: job.conclusion })
    }
  }
  const resultados = modosCatalogo.map(modo => {
    const job = ultimosJobs.get(modo)
    const resultado = { modo, commit: sha, tentativa: job?.numero ?? null, exit_code: null }
    if (!job) return resultado
    try {
      const arquivo = join(pasta, `homologacao-${modo}-tentativa-${job.numero}`, 'resultado.json')
      const evidencia = JSON.parse(readFileSync(arquivo, 'utf8'))
      if (evidencia?.modo === modo && evidencia.commit === sha && evidencia.tentativa === job.numero &&
          Number.isInteger(evidencia.exit_code)) {
        resultado.exit_code = evidencia.exit_code
      }
    } catch (erro) {
      if (!(erro instanceof SyntaxError) && erro.code !== 'ENOENT' && erro.code !== 'ENOTDIR') throw erro
    }
    return { ...resultado, conclusao_job: job.conclusao }
  })
  return {
    aprovado: matriz === 'success' && resultados.every(r => r.exit_code === 0 && r.conclusao_job === 'success'),
    resultados
  }
}

async function jobsDaTentativa(numero) {
  const { GITHUB_API_URL, GITHUB_REPOSITORY, GITHUB_RUN_ID, GH_TOKEN } = process.env
  const url = new URL(`${GITHUB_API_URL}/repos/${GITHUB_REPOSITORY}/actions/runs/${GITHUB_RUN_ID}/attempts/${numero}/jobs`)
  url.searchParams.set('per_page', '100')
  const jobs = []
  for (let pagina = 1; ; pagina++) {
    url.searchParams.set('page', String(pagina))
    const resposta = await fetch(url, {
      headers: { Authorization: `Bearer ${GH_TOKEN}`, Accept: 'application/vnd.github+json' },
      signal: AbortSignal.timeout(30_000)
    })
    if (!resposta.ok) throw new Error(`Consulta de jobs da tentativa ${numero}: HTTP ${resposta.status}.`)
    const { jobs: paginaJobs, total_count: total } = await resposta.json()
    jobs.push(...paginaJobs)
    if (jobs.length === total) return jobs
    if (!paginaJobs.length || jobs.length > total) throw new Error('Paginação de jobs inconsistente.')
  }
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const { GITHUB_SHA, GITHUB_RUN_ATTEMPT, MATRIZ_RESULTADO, GITHUB_STEP_SUMMARY } = process.env
  const { aprovado, resultados } = await consolidarCatalogo({
    sha: GITHUB_SHA, tentativa: Number(GITHUB_RUN_ATTEMPT), matriz: MATRIZ_RESULTADO,
    pasta: 'resultados', jobsDaTentativa
  })
  writeFileSync('consolidado.json', JSON.stringify(resultados, null, 2))
  const linhas = ['| Modo | Tentativa | Resultado |', '|---|---|---|']
  for (const r of resultados) {
    const estado = r.exit_code === null ? 'Sem evidência válida'
      : r.exit_code === 0 && r.conclusao_job === 'success' ? 'OK' : 'Falha'
    linhas.push(`| ${r.modo} | ${r.tentativa ?? '—'} | ${estado} |`)
  }
  appendFileSync(GITHUB_STEP_SUMMARY, linhas.join('\n') + '\n')
  process.exitCode = aprovado ? 0 : 1
}
