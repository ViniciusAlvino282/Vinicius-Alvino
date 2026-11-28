import { spawn } from 'node:child_process'
import { once } from 'node:events'

import assert from 'node:assert/strict'
import { mkdtemp, readFile, rm, writeFile } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { test } from 'node:test'
import { randomUUID } from 'node:crypto'
import { comporNomeCriacao, criarJournalCriacao, gerarReferenciaCriacao } from '../src/journalCriacaoGrupo.js'

test('referencia compacta preservada ao reduzir nome Unicode', () => {
  const referencia = gerarReferenciaCriacao()
  assert.match(referencia, /^[0-9A-HJKMNP-TV-Z]{16}$/)
  const nome = comporNomeCriacao('Curso ' + String.fromCodePoint(0x1f9d8).repeat(100), referencia)
  assert.ok(Buffer.byteLength(nome) <= 100)
  assert.ok(nome.endsWith(' [MG-' + referencia + ']'))
  assert.ok(!nome.includes(String.fromCodePoint(65533)))
})

test('journal assinado preserva o primeiro retorno e rejeita adulteracao', async t => {
  const diretorio = await mkdtemp(join(tmpdir(), 'magika-journal-test-'))
  t.after(() => rm(diretorio, { recursive: true, force: true }))
  const chave = '12'.repeat(32)
  const ambiente = 'SIMULACAO'
  const journal = criarJournalCriacao({ diretorio, ambiente, chave })
  const referencia = gerarReferenciaCriacao()
  const entrada = { operacaoId: randomUUID(), turmaId: randomUUID(), referencia,
    conta: '491760000000@s.whatsapp.net', nome: comporNomeCriacao('Curso', referencia),
    jid: '123456789@g.us' }
  assert.equal(await journal.ler(entrada.operacaoId), null)
  await journal.gravar(entrada)
  const inicial = await journal.ler(entrada.operacaoId)
  await journal.gravar(entrada)
  await assert.rejects(journal.gravar({ ...entrada, jid: '987654321@g.us' }), /divergente/)
  assert.deepEqual(await journal.ler(entrada.operacaoId), inicial)
  const outroAmbiente = criarJournalCriacao({ diretorio, ambiente: 'PRODUCAO', chave })
  assert.equal(await outroAmbiente.ler(entrada.operacaoId), null)
  const arquivo = join(diretorio, ambiente, entrada.operacaoId + '.json')
  const conteudo = await readFile(arquivo, 'utf8')
  await writeFile(arquivo, conteudo.replace('123456789@g.us', '987654321@g.us'))
  await assert.rejects(journal.ler(entrada.operacaoId), /Integridade/)
})

test('registro sincronizado sobrevive ao encerramento abrupto do processo gravador', { timeout: 10000 }, async t => {
  const diretorio = await mkdtemp(join(tmpdir(), 'magika-journal-restart-'))
  t.after(() => rm(diretorio, { recursive: true, force: true }))
  const chave = 'ab'.repeat(32)
  const ambiente = 'SIMULACAO'
  const referencia = gerarReferenciaCriacao()
  const entrada = { operacaoId: randomUUID(), turmaId: randomUUID(), referencia,
    conta: '491760000000@s.whatsapp.net', nome: comporNomeCriacao('Curso', referencia), jid: '12345@g.us' }
  const modulo = new URL('../src/journalCriacaoGrupo.js', import.meta.url).href
  const script = [
    'import { criarJournalCriacao } from ' + JSON.stringify(modulo),
    'const journal = criarJournalCriacao(' + JSON.stringify({ diretorio, ambiente, chave }) + ')',
    'await journal.gravar(' + JSON.stringify(entrada) + ')',
    'process.stdout.write("gravado")',
    'setInterval(() => {}, 1000)'
  ].join(String.fromCharCode(10))
  const filho = spawn(process.execPath, ['--input-type=module', '-e', script], { stdio: ['ignore','pipe','ignore'] })
  t.after(() => { if (filho.exitCode === null && filho.signalCode === null) filho.kill('SIGKILL') })
  const encerrado = once(filho, 'exit')
  const barreira = Promise.race([once(filho.stdout, 'data'), encerrado.then(() => { throw new Error('Gravador encerrou antes da barreira.') })])
  const [mensagem] = await barreira
  assert.equal(mensagem.toString(), 'gravado')
  filho.kill('SIGKILL')
  await encerrado
  const registro = await criarJournalCriacao({ diretorio, ambiente, chave }).ler(entrada.operacaoId)
  assert.equal(registro.jid, entrada.jid)
})
