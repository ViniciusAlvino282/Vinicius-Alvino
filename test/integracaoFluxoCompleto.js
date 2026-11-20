import { randomUUID } from 'node:crypto'
import { spawnSync } from 'node:child_process'
import { createClient } from '@supabase/supabase-js'

const env = process.env
const turmaId = env.WORKER_CRIACAO_TURMA_ID
const alunoId = env.WORKER_INTEGRACAO_ALUNO_ID
const produtoRenovacaoId = env.WORKER_INTEGRACAO_PRODUTO_RENOVACAO_ID
const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i
for (const [nome, valor] of Object.entries({
  WORKER_CRIACAO_TURMA_ID: turmaId,
  WORKER_INTEGRACAO_ALUNO_ID: alunoId,
  WORKER_INTEGRACAO_PRODUTO_RENOVACAO_ID: produtoRenovacaoId
})) {
  if (!uuid.test(valor || '')) throw new Error(nome + ' exige UUID de fixture.')
}
if (env.WORKER_INTEGRACAO_CONFIRMA_TURMA_TESTE !== 'SIM') {
  throw new Error('Confirme que os IDs informados pertencem exclusivamente a fixtures.')
}
if (!env.SUPABASE_URL || !env.SUPABASE_SECRET_KEY) throw new Error('Configure credenciais Supabase.')
const db = createClient(env.SUPABASE_URL, env.SUPABASE_SECRET_KEY, {
  auth: { persistSession: false, autoRefreshToken: false }
})
async function query(promise, contexto) {
  const { data, error } = await promise
  if (error) throw new Error(contexto + ': ' + error.message)
  return data
}
function worker(file, vars) {
  const result = spawnSync(process.execPath, [file], {
    env: { ...env, ...vars },
    stdio: 'inherit'
  })
  if (result.error) throw result.error
  if (result.status !== 0) throw new Error(file + ' terminou com status ' + result.status)
}
async function operacaoPorPagamento(pagamentoId, grupoId) {
  const rows = await query(db.from('operacoes_grupo_whatsapp')
    .select('id, status, tipo_concessao')
    .eq('pagamento_id', pagamentoId).eq('grupo_id', grupoId)
    .eq('acao', 'adicionar'), 'Operacao')
  if (rows.length !== 1) throw new Error('Esperada uma operacao de inclusao; encontradas ' + rows.length)
  return rows[0]
}
async function periodoPorPagamento(pagamentoId) {
  const rows = await query(db.from('periodos_acesso')
    .select('id, inicio_em, termina_em, status')
    .eq('pagamento_id', pagamentoId), 'Periodo')
  if (rows.length !== 1) throw new Error('Esperado um periodo de acesso; encontrados ' + rows.length)
  return rows[0]
}
function exigir(condicao, mensagem) { if (!condicao) throw new Error(mensagem) }


// Preflight obrigatorio: a primeira mutacao so ocorre apos verificar a fixture.
const turma = await query(db.from('turmas').select('id, nome, curso_id').eq('id', turmaId).single(), 'Turma')
const alunoFixture = await query(db.from('alunos').select('id, nome, telefone').eq('id', alunoId).single(), 'Aluno')
const produtoFixture = await query(db.from('produtos')
  .select('id, nome, tipo, ativo, curso_id, turma_id')
  .eq('id', produtoRenovacaoId).single(), 'Produto')
const prefixoFixture = /^TESTE[ _-]|^INTEGRACAO[ _-]/i
exigir(prefixoFixture.test(turma.nome) && prefixoFixture.test(alunoFixture.nome) &&
  prefixoFixture.test(produtoFixture.nome),
  'Todos os registros precisam ter nomes iniciados por TESTE ou INTEGRACAO.')
exigir(produtoFixture.tipo === 'periodo_acesso' && produtoFixture.ativo === true,
  'Produto de renovacao nao esta ativo ou possui tipo incorreto.')
exigir((!produtoFixture.turma_id || produtoFixture.turma_id === turmaId) &&
  (!produtoFixture.curso_id || produtoFixture.curso_id === turma.curso_id),
  'Produto de renovacao nao corresponde a turma/curso de teste.')
const gruposExistentes = await query(db.from('turmas_grupos_whatsapp')
  .select('id').eq('turma_id', turmaId).eq('ativo', true).limit(1), 'Grupos existentes')
exigir(gruposExistentes.length === 0, 'A fixture ja possui grupo ativo; nao reutilizar.')
const matriculasFixture = await query(db.from('matriculas')
  .select('id, status').eq('turma_id', turmaId).eq('aluno_id', alunoId), 'Matriculas da fixture')
exigir(matriculasFixture.length === 1 && matriculasFixture[0].status === 'ativa',
  'Esperada uma unica matricula ativa para o primeiro aluno.')
const pagamentosFixture = await query(db.from('pagamentos')
  .select('id, status').eq('matricula_id', matriculasFixture[0].id)
  .eq('status', 'aprovado'), 'Pagamento inicial')
exigir(pagamentosFixture.length === 1, 'Esperado um unico pagamento inicial aprovado.')
const outrasMatriculas = await query(db.from('matriculas')
  .select('id').eq('turma_id', turmaId).neq('aluno_id', alunoId).limit(1), 'Outras matriculas')
exigir(outrasMatriculas.length === 0, 'Fixture deve ter apenas um aluno matriculado.')
console.log('Preflight aprovado: fixture exclusiva, sem grupo, aluno e pagamento elegiveis.')

console.log('ETAPA 1: criacao de grupo (Supabase real, WhatsApp simulado)')
worker('src/workerCriacaoGrupos.js', { WORKER_CRIACAO_MODE: 'INTEGRACAO' })
const vinculos = await query(db.from('turmas_grupos_whatsapp')
  .select('grupo_whatsapp_id').eq('turma_id', turmaId).eq('ativo', true), 'Vinculo da turma')
exigir(vinculos.length === 1, 'A turma deve ter exatamente um grupo ativo.')
const grupoId = vinculos[0].grupo_whatsapp_id
const grupo = await query(db.from('grupos_whatsapp').select('id, whatsapp_group_id, autorizado, disponivel_no_whatsapp')
  .eq('id', grupoId).single(), 'Grupo')
exigir(grupo.autorizado && grupo.disponivel_no_whatsapp, 'Grupo nao autorizado.')

const operacoes = await query(db.from('operacoes_grupo_whatsapp')
  .select('id, pagamento_id, aluno_id, status').eq('grupo_id', grupoId)
  .eq('aluno_id', alunoId).eq('tipo_concessao', 'primeira_concessao')
  .eq('acao', 'adicionar'), 'Inclusao inicial')
exigir(operacoes.length === 1 && operacoes[0].status === 'pendente',
  'Esperada uma inclusao inicial pendente para o aluno de teste.')
const primeira = operacoes[0]
const alunoTeste = await query(db.from('alunos').select('telefone').eq('id', alunoId).single(), 'Aluno de teste')

console.log('ETAPA 2: inclusao do primeiro aluno')
worker('src/workerInclusaoGrupos.js', {
  WORKER_INCLUSAO_MODE: 'INTEGRACAO',
  WORKER_INCLUSAO_OPERACAO_ID: primeira.id,
  WORKER_INTEGRACAO_PARTICIPANTES_INICIAIS: alunoTeste.telefone
})
const operacaoInicial = await operacaoPorPagamento(primeira.pagamento_id, grupoId)
exigir(operacaoInicial.status === 'concluida', 'Inclusao inicial nao concluida.')
const periodoInicial = await periodoPorPagamento(primeira.pagamento_id)

console.log('ETAPA 3: registrar renovacao e verificar novo periodo')
const referencia = 'INTEGRACAO-' + randomUUID()
const retorno = await query(db.rpc('registrar_renovacao_acesso', {
  p_aluno_id: alunoId,
  p_grupo_id: grupoId,
  p_produto_id: produtoRenovacaoId,
  p_provedor: 'manual',
  p_referencia_externa: referencia,
  p_status_pagamento: 'aprovado'
}), 'Renovacao')
const renovacao = Array.isArray(retorno) ? retorno[0] : retorno
exigir(renovacao?.pagamento_id, 'Renovacao nao retornou pagamento.')
const opRenovacao = await operacaoPorPagamento(renovacao.pagamento_id, grupoId)
exigir(opRenovacao.status === 'pendente', 'Operacao de renovacao nao esta pendente.')
worker('src/workerInclusaoGrupos.js', {
  WORKER_INCLUSAO_MODE: 'INTEGRACAO',
  WORKER_INCLUSAO_OPERACAO_ID: opRenovacao.id,
  WORKER_INTEGRACAO_PARTICIPANTES_INICIAIS: alunoTeste.telefone
})
const opFinal = await operacaoPorPagamento(renovacao.pagamento_id, grupoId)
exigir(opFinal.status === 'concluida', 'Renovacao nao concluida.')
const periodoRenovado = await periodoPorPagamento(renovacao.pagamento_id)
exigir(new Date(periodoRenovado.inicio_em).getTime() === new Date(periodoInicial.termina_em).getTime(),
  'Renovacao nao iniciou no fim do periodo anterior.')
exigir(new Date(periodoRenovado.termina_em) > new Date(periodoRenovado.inicio_em),
  'Periodo renovado invalido.')
console.log(JSON.stringify({
  status: 'aprovado',
  turmaId, grupoId, primeiraOperacaoId: primeira.id,
  periodoInicial, operacaoRenovacaoId: opRenovacao.id, periodoRenovado
}, null, 2))
console.log('Fixtures permanecem no Supabase para verificacao e limpeza posterior.')
