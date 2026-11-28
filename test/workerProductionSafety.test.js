import test from 'node:test'
import assert from 'node:assert/strict'
import { spawnSync } from 'node:child_process'
import { fileURLToPath } from 'node:url'

const raiz = fileURLToPath(new URL('../', import.meta.url))
const operacaoId = '00000000-0000-4000-8000-000000000001'

const workers = [
  {
    arquivo: 'src/workerCriacaoGrupos.js',
    variaveis: {
      WORKER_CRIACAO_MODE: 'PRODUCAO',
      WORKER_CRIACAO_TURMA_ID: operacaoId,
      WORKER_CRIACAO_CONFIRMA_WHATSAPP: 'SIM'
    },
    mensagemDedicado: 'uma sessao WhatsApp autorizada',
    mensagemDiretorio: 'WA_AUTH_DIR deve apontar para uma pasta absoluta da sessao autorizada'
  },
  {
    arquivo: 'src/workerInclusaoGrupos.js',
    variaveis: {
      WORKER_INCLUSAO_MODE: 'PRODUCAO',
      WORKER_INCLUSAO_LIMIT: '1',
      WORKER_INCLUSAO_OPERACAO_ID: operacaoId,
      WORKER_INCLUSAO_CONFIRMA_ADICAO: 'SIM'
    },
    mensagemDedicado: 'WA_DEDICADO_CONFIRMADO=SIM',
    mensagemDiretorio: 'WA_AUTH_DIR deve apontar para um diret.rio absoluto'
  },
  {
    arquivo: 'src/workerGrupos.js',
    variaveis: {
      WORKER_GRUPOS_MODE: 'PRODUCAO',
      WORKER_GRUPOS_LIMIT: '1',
      WORKER_GRUPOS_OPERACAO_ID: operacaoId,
      WORKER_GRUPOS_CONFIRMA_REMOCAO: 'SIM'
    },
    mensagemDedicado: 'sessão pertence a um número WhatsApp dedicado',
    mensagemDiretorio: 'WA_AUTH_DIR deve apontar para uma pasta absoluta de sessão dedicada'
  }
]

function executar(worker, extras = {}) {
  return spawnSync(
    process.execPath,
    [worker.arquivo],
    {
      cwd: raiz,
      encoding: 'utf8',
      env: {
        ...process.env,
        SUPABASE_URL: 'https://example.supabase.co',
        SUPABASE_SECRET_KEY: 'chave-de-teste',
        WORKER_CONFIRMA_PRODUCAO: 'SIM',
        ...worker.variaveis,
        ...extras
      },
      timeout: 10000
    }
  )
}

for (const worker of workers) {
  test(`${worker.arquivo} bloqueia produção sem confirmação de número dedicado`, () => {
    const resultado = executar(worker, {
      WA_DEDICADO_CONFIRMADO: 'NAO',
      WA_PESSOAL_AUTORIZADO: 'NAO',
      WA_AUTH_DIR: '/tmp/wa-homologacao'
    })

    assert.equal(resultado.status, 1)
    assert.match(resultado.stderr, new RegExp(worker.mensagemDedicado))
  })

  test(`${worker.arquivo} bloqueia produção sem diretório absoluto dedicado`, () => {
    const resultado = executar(worker, {
      WA_DEDICADO_CONFIRMADO: 'SIM',
      WA_AUTH_DIR: ''
    })

    assert.equal(resultado.status, 1)
    assert.match(resultado.stderr, new RegExp(worker.mensagemDiretorio))
  })
}
