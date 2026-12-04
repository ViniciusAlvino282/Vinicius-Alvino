import assert from 'node:assert/strict'
import { spawn } from 'node:child_process'
import { readFileSync, realpathSync, statSync } from 'node:fs'
import { isAbsolute, join } from 'node:path'
import { fileURLToPath, pathToFileURL } from 'node:url'
import { parseEnv } from 'node:util'

const papeis = {
  notificacao: ['worker.js','WORKER_MODE'],
  inclusao: ['workerInclusaoGrupos.js','WORKER_INCLUSAO_MODE'],
  remocao: ['workerGrupos.js','WORKER_GRUPOS_MODE'],
  criacao: ['workerCriacaoGrupos.js','WORKER_CRIACAO_MODE']
}
const obrigatorias=['SUPABASE_URL','SUPABASE_PUBLISHABLE_KEY','WORKER_AUTH_EMAIL','WORKER_AUTH_PASSWORD',
  'WORKER_OPERACIONAL_ID','WORKER_BOT_ID','WORKER_SESSAO_ID','WA_AUTH_DIR','WA_CONTA_AUTORIZADA']
const uuid=/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/i
const permitidas=new Set([...obrigatorias,'WORKER_CONFIRMA_PRODUCAO','WA_DEDICADO_CONFIRMADO',
  'WA_BAILEYS_VERSION','WORKER_LIMIT','WORKER_INTERVALO_SEG','ENVIO_DELAY_MIN_MS','ENVIO_DELAY_MAX_MS','ENVIO_TETO_DIARIO',
  'WORKER_INCLUSAO_OPERACAO_ID','WORKER_INCLUSAO_CONFIRMA_ADICAO','WORKER_GRUPOS_OPERACAO_ID','WORKER_GRUPOS_CONFIRMA_REMOCAO',
  'WORKER_CRIACAO_TURMA_ID','WORKER_CRIACAO_MAX_PARTICIPANTES','WORKER_CRIACAO_CONFIRMA_WHATSAPP',
  'WA_CRIACAO_JOURNAL_DIR','WA_CRIACAO_JOURNAL_HMAC','WA_NOTIFICACAO_JOURNAL_DIR','WA_NOTIFICACAO_JOURNAL_HMAC'])
export function validarConfiguracoesWorkers(configuracoes) {
  const valores=Object.keys(papeis).map(papel=>{
    const cfg=configuracoes[papel]
    assert.ok(cfg && Object.keys(cfg).every(k=>permitidas.has(k)), 'Variável não autorizada na configuração')
    assert.ok(obrigatorias.every(k=>cfg[k]?.trim()), 'Configuração dedicada incompleta')
    assert.ok(['WORKER_OPERACIONAL_ID','WORKER_BOT_ID','WORKER_SESSAO_ID'].every(k=>uuid.test(cfg[k])), 'Vínculo inválido')
    assert.match(cfg.SUPABASE_PUBLISHABLE_KEY,/^sb_publishable_[A-Za-z0-9_-]+$/)
    assert.ok(isAbsolute(cfg.WA_AUTH_DIR),'Sessão WhatsApp deve usar caminho absoluto')
    return cfg
  })
  for (const campo of ['WORKER_AUTH_EMAIL','WORKER_OPERACIONAL_ID']) {
    assert.equal(new Set(valores.map(c=>c[campo].trim().toLowerCase())).size,4,'Identidades devem ser distintas')
  }
  for (const campo of ['SUPABASE_URL','WORKER_BOT_ID','WORKER_SESSAO_ID','WA_CONTA_AUTORIZADA']) {
    assert.equal(new Set(valores.map(c=>c[campo])).size,1,'Projeto, bot, sessão e conta devem ser compartilhados')
  }
  const caminhos=valores.map(c=>realpathSync(c.WA_AUTH_DIR))
  assert.equal(new Set(caminhos).size,1,'Os processos devem usar o mesmo diretório canônico')
  assert.ok(statSync(caminhos[0]).isDirectory(),'Diretório da sessão inválido')
  return caminhos[0]
}

function main([papel,pasta]) {
  assert.ok(Object.hasOwn(papeis,papel) && pasta,'Informe a finalidade e a pasta com as quatro configurações')
  const cfg=Object.fromEntries(Object.keys(papeis).map(nome=>[nome,parseEnv(readFileSync(join(pasta,nome+'.env'),'utf8'))]))
  const diretorio=validarConfiguracoesWorkers(cfg)
  const [script,modo]=papeis[papel]
  const env={...Object.fromEntries(['SystemRoot','WINDIR','TEMP','TMP','TMPDIR','PATH','HOME','USERPROFILE'].flatMap(
    chave=>process.env[chave]===undefined?[]:[[chave,process.env[chave]]])),
    ...cfg[papel],WA_AUTH_DIR:diretorio,[modo]:'PRODUCAO'}
  assert.equal(env.WORKER_CONFIRMA_PRODUCAO,'SIM','Execução operacional requer confirmação explícita')
  assert.equal(env.WA_DEDICADO_CONFIRMADO,'SIM','A conta deve ser dedicada ao bot')
  const filho=spawn(process.execPath,[fileURLToPath(new URL(script,import.meta.url))],{env,stdio:'inherit'})
  const interromper=()=>filho.kill('SIGINT')
  const terminar=()=>filho.kill('SIGTERM')
  process.on('SIGINT',interromper)
  process.on('SIGTERM',terminar)
  filho.once('error',()=>{console.error('[ERRO] Magika CRM | Operação controlada | Falha ao iniciar o worker dedicado.');process.exitCode=1})
  filho.once('close',(codigo)=>{
    process.off('SIGINT',interromper)
    process.off('SIGTERM',terminar)
    process.exitCode=codigo??1
  })
}
if(process.argv[1]&&import.meta.url===pathToFileURL(process.argv[1]).href){
  try {main(process.argv.slice(2))}
  catch {console.error('[BLOQUEADO] Magika CRM | Operação controlada | A configuração dedicada não atende às condições de execução.');process.exitCode=1}
}
