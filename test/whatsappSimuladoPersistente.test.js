import assert from 'node:assert/strict'
import { spawnSync } from 'node:child_process'
import { randomBytes, randomUUID } from 'node:crypto'
import { mkdtemp, rm, writeFile } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { test } from 'node:test'
import { createBaileysGroupAdapter } from '../src/baileysGrupos.js'
import { criarAutoridadeWhatsAppSimulado } from '../src/autoridadeWhatsAppSimulado.js'
import { criarJournalCriacao } from '../src/journalCriacaoGrupo.js'
import { criarAdaptadorWhatsAppSimulado } from '../src/whatsappSimuladoPersistente.js'

test('recupera evento após perda de resposta sem recriar e isola o journal', async t => {
  const diretorio = await mkdtemp(join(tmpdir(), 'magika-journal-autoridade-'))
  t.after(() => rm(diretorio, { recursive: true, force: true }))
  const execucaoId = randomUUID()
  const namespaceId = randomUUID()
  const operacaoId = randomUUID()
  const conta = '558191000001@s.whatsapp.net'
  const efeito = {
    execucaoId, namespaceId, operacaoId, conta, eventoId: randomUUID(), turmaId: randomUUID(),
    referencia: '7K4M9X2P8D6R3N5T', nome: 'Fixture [MG-7K4M9X2P8D6R3N5T]',
    jid: `mg-int-${operacaoId}@g.us`, recebidoEm: new Date().toISOString()
  }
  const config = { diretorio, ambiente: 'INTEGRACAO', chave: randomBytes(32).toString('hex'), execucaoId, namespaceId }
  let chamadas = 0
  let persistido
  const transporte = {
    criar() {
      chamadas++
      persistido = efeito
      throw new Error('Resposta perdida')
    }
  }
  const criarAdapter = () => criarAdaptadorWhatsAppSimulado({
    execucaoId, conta, transporte, localizarEfeito: () => persistido, journal: criarJournalCriacao(config)
  })
  await assert.rejects(criarAdapter().criarGrupo(efeito.nome, [], { operacaoId }), /Resposta perdida/)
  assert.equal(await criarJournalCriacao(config).ler(operacaoId), null)
  assert.deepEqual(await criarAdapter().recuperarEfeito(operacaoId), efeito)
  assert.equal((await criarJournalCriacao(config).ler(operacaoId)).eventoId, efeito.eventoId)
  const leitor = spawnSync(process.execPath, ['--input-type=module', '-e', `
    import { readFileSync } from 'node:fs';
    import { criarJournalCriacao } from ${JSON.stringify(new URL('../src/journalCriacaoGrupo.js', import.meta.url).href)};
    const { config, operacaoId } = JSON.parse(readFileSync(0, 'utf8'));
    const registro = await criarJournalCriacao(config).ler(operacaoId);
    process.stdout.write(registro.eventoId);
  `], { input: JSON.stringify({ config, operacaoId }), encoding: 'utf8', timeout: 5000 })
  assert.equal(leitor.status, 0, leitor.stderr)
  assert.equal(leitor.stdout, efeito.eventoId)
  assert.equal(await criarJournalCriacao({ ...config, execucaoId: randomUUID() }).ler(operacaoId), null)
  assert.equal(chamadas, 1)
  await writeFile(join(diretorio, 'INTEGRACAO', namespaceId, execucaoId, operacaoId + '.json'), '{}')
  await assert.rejects(criarAdapter().recuperarEfeito(operacaoId), /Integridade/)
})

test('a autoridade consulta SQL parametrizado e o adaptador real rejeita JID reservado antes do socket', async () => {
  const execucao = randomUUID()
  const operacao = randomUUID()
  const titular = randomUUID()
  const autoridade = criarAutoridadeWhatsAppSimulado({
    async query(sql, parametros) {
      assert.match(sql, /acionar_transporte_simulado\(\$1,\$2,\$3,\$4,\$5\)/)
      assert.deepEqual(parametros, [execucao, titular, 'alterar', operacao, 'remover'])
      return { rows: [{ resultado: { eventoId: operacao } }] }
    }
  }, titular)
  assert.deepEqual(await autoridade.alterar(execucao, operacao, 'remover'), { eventoId: operacao })
  const real = createBaileysGroupAdapter(new Proxy({}, {
    get() { assert.fail('Socket acessado com identificador reservado') }
  }))
  await assert.rejects(real.consultarGrupo(`mg-int-${operacao}@g.us`), /Identificador/)
})
