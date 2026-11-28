
import assert from 'node:assert/strict'
import { spawnSync } from 'node:child_process'
import test from 'node:test'
import { fileURLToPath } from 'node:url'

const worker = fileURLToPath(new URL('../src/workerCriacaoGrupos.js', import.meta.url))
const protecao = 'data:text/javascript,' + encodeURIComponent([
  'import {registerHooks} from "node:module";',
  'registerHooks({resolve(id, ctx, next) {',
  '  if (id === "@supabase/supabase-js" || id === "./whatsapp.js")',
  '    throw new Error("TRANSPORTE_REAL_IMPORTADO");',
  '  return next(id,ctx);',
  '}});'
].join(String.fromCharCode(10)))

for (const [cenario, url] of [
  ['mesmo host', 'https://mesmo-projeto.invalid'],
  ['outro host', 'https://outro-projeto.invalid'],
  ['execucao ausente', ''],
  ['origem loopback autorizada', 'http://127.0.0.1:54321']
]) {
  test('INTEGRACAO falha antes de importar clientes reais com ' + cenario, () => {
    const r = spawnSync(process.execPath, ['--import', protecao, worker], {
      encoding: 'utf8',
      env: {
        ...process.env,
        WORKER_CRIACAO_MODE: 'INTEGRACAO',
        WORKER_CRIACAO_TURMA_ID: 'aaaaaaaa-0000-4000-8000-000000000001',
        WORKER_CRIACAO_MAX_PARTICIPANTES: '2',
        WORKER_CRIACAO_CONFIRMA_FIXTURES: 'SIM',
        SUPABASE_URL: cenario === 'origem loopback autorizada' ? url : 'https://mesmo-projeto.invalid',
        INTEGRACAO_CONFIRMADA: 'SIM',
        INTEGRACAO_ORIGEM_AUTORIZADA: cenario === 'origem loopback autorizada' ? url : '',
        SUPABASE_INTEGRACAO_URL: url,
        SUPABASE_INTEGRACAO_SECRET_KEY: 'fixture-legada',
        INTEGRACAO_EXECUCAO_ID: url ? 'aaaaaaaa-0000-4000-8000-000000000002' : '',
        WA_AUTH_DIR: '/fixture/sessao-configurada',
        WA_CRIACAO_JOURNAL_DIR: '/fixture/journal-configurado',
        WA_CONTA_AUTORIZADA: '491760000000@s.whatsapp.net',
        WORKER_CRIACAO_CONFIRMA_WHATSAPP: 'SIM',
        WORKER_CONFIRMA_PRODUCAO: 'SIM',
        WA_DEDICADO_CONFIRMADO: 'SIM'
      },
      timeout: 5000
    })
    assert.equal(r.status, 1)
    assert.match(r.stderr, /INTEGRACAO bloqueada/)
    assert.doesNotMatch(r.stderr + r.stdout, /TRANSPORTE_REAL_IMPORTADO|fixture-legada/)
  })
}
