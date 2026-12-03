import assert from 'node:assert/strict'
import { test } from 'node:test'
import { randomUUID } from 'node:crypto'
import { mkdtemp, mkdir, rm, readFile, writeFile } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { criarJournalNotificacao, recuperarEvidenciasJournalNotificacao } from '../src/journalNotificacao.js'

async function fixture(t) {
  const base = await mkdtemp(join(tmpdir(), 'magika-notificacao-'))
  t.after(() => rm(base, { recursive: true, force: true }))
  const diretorio = join(base, 'journal'), diretorioAuth = join(base, 'auth')
  await mkdir(diretorio); await mkdir(diretorioAuth)
  const config = { diretorio, diretorioAuth, ambiente: 'SIMULACAO', execucaoId: randomUUID(), chave: 'ab'.repeat(32) }
  const entrada = { tentativaId: randomUUID(), notificacaoId: randomUUID(), workerId: randomUUID(),
    sessaoId: randomUUID(), messageId: 'FIXTURE123', fase: 'preparada', observadoEm: '2026-12-03T00:00:00.000Z' }
  return { config, entrada, journal: await criarJournalNotificacao(config) }
}
test('journal notificacao: persistencia, idempotencia e retorno correlacionado', async t => {
  const { config, entrada, journal } = await fixture(t)
  assert.equal(await journal.ler(entrada.tentativaId, 'preparada'), null)
  const inicial = await journal.gravar(entrada)
  await journal.gravar(entrada)
  await assert.rejects(journal.gravar({...entrada,messageId:'OUTRO'}), /divergente/)
  const retorno = {...entrada, fase:'retorno_local', observadoEm:'2026-12-03T00:00:01.000Z'}
  await assert.rejects(journal.gravar({...retorno, workerId:randomUUID()}), /Correlacao/)
  await assert.rejects(journal.gravar({...retorno, tentativaId:randomUUID()}), /Correlacao/)
  await journal.gravar(retorno)
  const reaberto = await criarJournalNotificacao(config)
  assert.deepEqual(await reaberto.ler(entrada.tentativaId,'preparada'), inicial)
  assert.equal((await reaberto.ler(entrada.tentativaId,'retorno_local')).fase,'retorno_local')
})
test('journal notificacao: adulteracao e isolamento', async t => {
  const { config, entrada, journal } = await fixture(t)
  await journal.gravar(entrada)
  const outro = await criarJournalNotificacao({...config,execucaoId:randomUUID()})
  assert.equal(await outro.ler(entrada.tentativaId,'preparada'),null)
  await assert.rejects(criarJournalNotificacao({...config,diretorioAuth:config.diretorio}), /sobreposto/)
  await assert.rejects(journal.ler('../escape','preparada'), /Identificador/)
  const path = join(config.diretorio,'notificacoes-v1',config.ambiente,config.execucaoId,entrada.tentativaId+'.preparada.json')
  const original = await readFile(path,'utf8')
  await writeFile(path,original.replace('FIXTURE123','FIXTURE456'))
  await assert.rejects(journal.ler(entrada.tentativaId,'preparada'), /Integridade/)
})
test('journal notificacao: concorrencia preserva exatamente um registro', async t => {
  const { entrada, journal } = await fixture(t)
  const resultados = await Promise.allSettled([journal.gravar(entrada),journal.gravar({...entrada,messageId:'CONFLITO'})])
  assert.equal(resultados.filter(x=>x.status==='fulfilled').length,1)
  assert.equal(resultados.filter(x=>x.status==='rejected').length,1)
  assert.ok(['FIXTURE123','CONFLITO'].includes((await journal.ler(entrada.tentativaId,'preparada')).messageId))
})
test('journal notificacao: nao aceita declaracao de entrega nem campos sensiveis no arquivo', async t => {
  const { entrada,journal } = await fixture(t)
  await assert.rejects(journal.gravar({...entrada,fase:'entregue'}),/Registro/)
  const gravado = await journal.gravar({...entrada,mensagem:'fixture',telefone:'fixture',token:'fixture'})
  for (const campo of ['mensagem','telefone','token']) assert.equal(Object.hasOwn(gravado,campo),false)
})

test('recuperacao administrativa reabre journal e repete envelope apos perda de resposta', async t => {
  const { config, entrada, journal } = await fixture(t)
  await journal.gravar(entrada)
  const chamadas = []
  const cliente = {
    async rpc(nome, parametros) {
      assert.equal(nome, 'crm_recuperar_evidencia_journal_notificacao')
      chamadas.push(parametros)
      if (chamadas.length === 1) throw new Error('Resposta perdida')
      return { data: { resultado: 'ja_registrada' } }
    }
  }
  const reaberto = await criarJournalNotificacao(config)
  const recuperar = () => recuperarEvidenciasJournalNotificacao({ journal: reaberto, tentativaId: entrada.tentativaId, cliente })
  await assert.rejects(recuperar(), /Resposta perdida/)
  assert.deepEqual(await recuperar(), [
    { fase: 'preparada', resultado: 'ja_registrada' },
    { fase: 'retorno_local', resultado: 'journal_ausente' }
  ])
  assert.deepEqual(chamadas[0], chamadas[1])
  const path = join(config.diretorio, 'notificacoes-v1', config.ambiente, config.execucaoId, entrada.tentativaId + '.preparada.json')
  await writeFile(path, (await readFile(path, 'utf8')).replace('FIXTURE123', 'ADULTERADO'))
  await assert.rejects(recuperar(), /Integridade/)
  assert.equal(chamadas.length, 2)
})
