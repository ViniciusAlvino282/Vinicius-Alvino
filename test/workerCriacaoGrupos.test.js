import test from 'node:test'
import assert from 'node:assert/strict'
import { spawnSync } from 'node:child_process'

test('worker executa simulacao isolada sem carregar sessao ou credenciais reais', () => {
  const processo = spawnSync(process.execPath, ['src/workerCriacaoGrupos.js'], {
    cwd: process.cwd(),
    encoding: 'utf8',
    env: { ...process.env, WORKER_CRIACAO_MODE: 'SIMULACAO' }
  })
  assert.equal(processo.status, 0, processo.stderr)
  assert.match(processo.stdout, /Supabase remoto: nao utilizado/)
  assert.match(processo.stdout, /WhatsApp\/Baileys: nao iniciado/)
  assert.match(processo.stdout, /\[MOCK\] groupCreate chamado/)
  assert.match(processo.stdout, /\"status\": \"confirmado\"/)
})

test('worker bloqueia producao sem confirmacoes explicitas', () => {
  const processo = spawnSync(process.execPath, ['src/workerCriacaoGrupos.js'], {
    cwd: process.cwd(),
    encoding: 'utf8',
    env: { ...process.env, WORKER_CRIACAO_MODE: 'PRODUCAO', WORKER_CRIACAO_TURMA_ID: '00000000-0000-4000-8000-000000000010' }
  })
  assert.equal(processo.status, 1)
  assert.match(processo.stderr, /Execucao bloqueada/)
})