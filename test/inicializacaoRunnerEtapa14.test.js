import assert from 'node:assert/strict'
import { spawn } from 'node:child_process'
import { randomUUID } from 'node:crypto'
import { once } from 'node:events'
import { mkdtemp, readFile, rm } from 'node:fs/promises'
import { connect } from 'node:net'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { createInterface } from 'node:readline'
import { setTimeout as esperar } from 'node:timers/promises'
import { test } from 'node:test'
import { fileURLToPath } from 'node:url'

const runner = new URL('../database/admin/rodar-simulador-etapa14.mjs', import.meta.url)
const hook = new URL('data:text/javascript,' + encodeURIComponent(`
import { registerHooks } from 'node:module'
const pg = ${JSON.stringify(`
  import { writeFileSync, unlinkSync } from 'node:fs'
  const modo = process.env.FIXTURE_MODO
  const vaga = process.env.FIXTURE_ARQUIVO + '.vaga'
  let tentativas = 0
  function ocupar() {
    try {
      writeFileSync(vaga, String(process.pid), { flag: 'wx' })
    } catch (erro) {
      if (erro.code === 'EEXIST') {
        throw Object.assign(new Error('fixture-confidencial'), { code: '53300' })
      }
      throw erro
    }
  }
  export class Client {
    async connect() {
      if (modo === 'autenticacao') throw Object.assign(new Error('fixture-confidencial'), { code: '28P01' })
      ocupar()
      this.ocupou = true
      if (++tentativas === 2 && modo === 'retry_liberacao') {
        throw Object.assign(new Error('fixture-confidencial'), { code: '53300' })
      }
    }
    async query() { return { rows: [{ total: 0 }] } }
    async end() { if (this.ocupou) unlinkSync(vaga) }
  }
  export class Pool {
    async connect() {
      ocupar()
      writeFileSync(process.env.FIXTURE_ARQUIVO, String(process.pid))
      if (modo === 'prematuro') {
        process.stderr.write('fixture-confidencial'.repeat(12000))
        process.exitCode = 7
        process.stdin.destroy()
        return new Promise(() => {})
      }
      if (modo === 'timeout') return new Promise(() => setInterval(() => {}, 1000))
      return {
        query: async sql => ({ rows: [sql.includes('pg_backend_pid()')
          ? { confirmada: modo !== 'sessao_incorreta' }
          : { valido: modo !== 'permissoes' }] }),
        release() {}
      }
    }
    on() {}
    async end() { unlinkSync(vaga) }
  }
`)}
registerHooks({ resolve(specifier, context, next) {
  if (specifier === 'pg') return { url: 'data:text/javascript,' + encodeURIComponent(pg), shortCircuit: true }
  return next(specifier, context)
} })
`))

async function executar(t, modo, { envelopeInvalido = false } = {}) {
  const pasta = await mkdtemp(join(tmpdir(), 'magika-inicializacao-'))
  t.after(() => rm(pasta, { recursive: true, force: true }))
  const arquivo = join(pasta, 'pid')
  const env = { ...process.env }
  delete env.FORCE_COLOR
  const processo = spawn(process.execPath, [fileURLToPath(runner), 'autoridade'], {
    env: { ...env, NODE_OPTIONS: '--import=' + hook.href, FIXTURE_MODO: modo, FIXTURE_ARQUIVO: arquivo },
    timeout: 20000
  })
  const saida = []
  let porta
  const linhas = createInterface({ input: processo.stdout })
  linhas.on('line', linha => {
    saida.push(linha)
    if (linha.startsWith('PORTA=')) {
      porta = Number(linha.slice(6))
      if (modo === 'interrupcao') processo.kill()
      else processo.stdin.end()
    }
  })
  let stderr = ''
  processo.stderr.setEncoding('utf8')
  processo.stderr.on('data', trecho => { stderr += trecho })
  const config = {
    execucaoId: randomUUID(), token: 'b'.repeat(64), expiraEm: Date.now() + 120000,
    banco: 'magika_adaptador_b178e92c', usuario: 'magika_login_fixture', senha: 'fixture-confidencial'
  }
  const envelope = envelopeInvalido ? 'invalido!' : Buffer.from(JSON.stringify(config)).toString('base64')
  processo.stdin.write(envelope + '\n')
  const [codigo, sinal] = await once(processo, 'close')
  processo.stdin.destroy()
  if (modo === 'interrupcao') assert.ok(sinal || codigo !== 0)
  else assert.equal(sinal, null)
  assert.ok(![...saida, stderr].join('\n').includes(config.senha))
  assert.ok(![...saida, stderr].join('\n').includes(config.token))
  if (['permissoes', 'prematuro', 'timeout', 'normal', 'sessao_incorreta', 'retry_liberacao'].includes(modo)) {
    const pid = Number(await readFile(arquivo, 'utf8'))
    assert.throws(() => process.kill(pid, 0), { code: 'ESRCH' })
  }
  if (modo === 'interrupcao') {
    const pid = Number(await readFile(arquivo, 'utf8'))
    for (let tentativa = 0; tentativa < 50; tentativa++) {
      try { process.kill(pid, 0) } catch (erro) {
        if (erro.code === 'ESRCH') break
        throw erro
      }
      await esperar(100)
    }
    assert.throws(() => process.kill(pid, 0), { code: 'ESRCH' })
  }
  return { codigo, saida, porta }
}

test('classifica JSON de entrada invalido antes de abrir o banco', async t => {
  const { codigo, saida } = await executar(t, 'json', { envelopeInvalido: true })
  assert.equal(codigo, 1)
  assert.ok(saida.includes('FALHA=json_runner:sem_codigo'))
})

test('distingue autenticacao recusada e papel sem os privilegios exigidos', async t => {
  const autenticacao = await executar(t, 'autenticacao')
  assert.equal(autenticacao.codigo, 1)
  assert.ok(autenticacao.saida.includes('FALHA=preflight_autenticacao_pg:28P01'))
  const permissoes = await executar(t, 'permissoes')
  assert.equal(permissoes.codigo, 1)
  assert.ok(permissoes.saida.includes('FALHA_SERVIDOR=papel_incompativel:sem_codigo'))
  assert.ok(permissoes.saida.includes('SAIDA_SERVIDOR=1'))
})

test('drena stderr e identifica saida prematura do servidor', async t => {
  const { codigo, saida } = await executar(t, 'prematuro')
  assert.equal(codigo, 1)
  assert.ok(saida.includes('SAIDA_SERVIDOR=7'))
})

test('encerra o servidor bloqueado quando vence o prazo de prontidao', async t => {
  const { codigo, saida } = await executar(t, 'timeout')
  assert.equal(codigo, 1)
  assert.ok(saida.includes('PRONTIDAO=timeout'))
  assert.ok(saida.includes('FALHA=autenticacao_pg:sem_codigo'))
})

test('confirma prontidao, encerramento e porta HTTP liberada com uma vaga PostgreSQL', async t => {
  const { codigo, saida, porta } = await executar(t, 'normal')
  assert.equal(codigo, 0)
  assert.ok(porta > 0)
  assert.ok(saida.includes('Servidor encerrou com codigo 0. Porta recusou conexao. Sessoes do servidor: 0.'))
  const socket = connect({ host: '127.0.0.1', port: porta })
  const [erro] = await once(socket, 'error')
  assert.equal(erro.code, 'ECONNREFUSED')
})

test('recusa prontidao quando o backend nao confirma sua propria sessao', async t => {
  const { codigo, saida, porta } = await executar(t, 'sessao_incorreta')
  assert.equal(codigo, 1)
  assert.equal(porta, undefined)
  assert.ok(saida.includes('FALHA_SERVIDOR=confirmar_sessao_servidor:sem_codigo'))
})

test('repete a verificacao apos a saida se o PostgreSQL ainda estiver liberando a vaga', async t => {
  const { codigo, saida } = await executar(t, 'retry_liberacao')
  assert.equal(codigo, 0)
  assert.ok(saida.includes('Servidor encerrou com codigo 0. Porta recusou conexao. Sessoes do servidor: 0.'))
})

test('fecha o servidor e a porta quando a interrupcao do runner fecha seu stdin', async t => {
  const { porta } = await executar(t, 'interrupcao')
  assert.ok(porta > 0)
  const socket = connect({ host: '127.0.0.1', port: porta })
  const [erro] = await once(socket, 'error')
  assert.equal(erro.code, 'ECONNREFUSED')
})
