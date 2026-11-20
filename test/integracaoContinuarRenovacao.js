import { randomUUID } from 'node:crypto'
import { spawnSync } from 'node:child_process'
import { createClient } from '@supabase/supabase-js'

const env = process.env
const turmaId = env.WORKER_CRIACAO_TURMA_ID
const alunoId = env.WORKER_INTEGRACAO_ALUNO_ID
const produtoId = env.WORKER_INTEGRACAO_PRODUTO_RENOVACAO_ID
const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i
if (![turmaId, alunoId, produtoId].every(v => uuid.test(v || '')) ||
    env.WORKER_INTEGRACAO_CONFIRMA_TURMA_TESTE !== 'SIM' ||
    !env.SUPABASE_URL || !env.SUPABASE_SECRET_KEY) {
  throw new Error('Fixture, confirmacao ou credenciais invalidas.')
}
const db = createClient(env.SUPABASE_URL, env.SUPABASE_SECRET_KEY, {
  auth: { persistSession: false, autoRefreshToken: false }
})
async function query(promise, contexto) {
  const { data, error } = await promise
  if (error) throw new Error(contexto + ': ' + error.message)
  return data
}
function exigir(condicao, mensagem) { if (!condicao) throw new Error(mensagem) }
const [turma, aluno, produto] = await Promise.all([
  query(db.from('turmas').select('id,nome,curso_id').eq('id', turmaId).single(), 'Turma'),
  query(db.from('alunos').select('id,nome,telefone').eq('id', alunoId).single(), 'Aluno'),
  query(db.from('produtos').select('id,nome,tipo,ativo,curso_id,turma_id').eq('id', produtoId).single(), 'Produto')
])
const prefixo = /^TESTE[ _-]|^INTEGRACAO[ _-]/i
exigir([turma.nome, aluno.nome, produto.nome].every(n => prefixo.test(n)),
  'Os registros devem ser fixtures ficticias.')
exigir(produto.tipo === 'periodo_acesso' && produto.ativo &&
  (!produto.turma_id || produto.turma_id === turmaId) &&
  (!produto.curso_id || produto.curso_id === turma.curso_id),
  'Produto nao corresponde a turma de teste.')
const vinculos = await query(db.from('turmas_grupos_whatsapp')
  .select('grupo_whatsapp_id').eq('turma_id', turmaId).eq('ativo', true), 'Vinculos')
exigir(vinculos.length === 1, 'Esperado exatamente um vinculo ativo.')
const grupoId = vinculos[0].grupo_whatsapp_id
const grupo = await query(db.from('grupos_whatsapp')
  .select('id,ativo,autorizado,disponivel_no_whatsapp,modo_operacao')
  .eq('id', grupoId).single(), 'Grupo')
exigir(grupo.ativo && grupo.autorizado && grupo.disponivel_no_whatsapp &&
  grupo.modo_operacao === 'operacao_controlada', 'Grupo nao esta autorizado.')
const matriculas = await query(db.from('matriculas').select('id,status')
  .eq('turma_id', turmaId).eq('aluno_id', alunoId), 'Matricula')
exigir(matriculas.length === 1 && matriculas[0].status === 'ativa',
  'Matricula inicial nao esta ativa.')
const pagamentos = await query(db.from('pagamentos').select('id')
  .eq('matricula_id', matriculas[0].id).eq('status', 'aprovado'), 'Pagamento inicial')
exigir(pagamentos.length === 1, 'Esperado um pagamento inicial aprovado.')
const periodos = await query(db.from('periodos_acesso')
  .select('id,inicio_em,termina_em,status')
  .eq('pagamento_id', pagamentos[0].id).eq('grupo_id', grupoId), 'Periodo inicial')
exigir(periodos.length === 1 && ['ativo','agendado'].includes(periodos[0].status),
  'Periodo inicial ausente ou invalido.')
const renovacoesExistentes = await query(db.from('operacoes_grupo_whatsapp')
  .select('id').eq('grupo_id', grupoId).eq('aluno_id', alunoId)
  .eq('tipo_concessao', 'renovacao').limit(1), 'Renovacoes anteriores')
exigir(renovacoesExistentes.length === 0,
  'Ja existe renovacao para esta fixture. Nao repetir.')
console.log('Preflight de continuacao aprovado; criacao e primeira inclusao preservadas.')
const referencia = 'INTEGRACAO-RENOVACAO-' + randomUUID()
const retorno = await query(db.rpc('registrar_renovacao_acesso', {
  p_aluno_id: alunoId,
  p_grupo_id: grupoId,
  p_produto_id: produtoId,
  p_provedor: 'manual',
  p_referencia_externa: referencia,
  p_status_pagamento: 'aprovado'
}), 'Registrar renovacao')
const renovacao = Array.isArray(retorno) ? retorno[0] : retorno
exigir(uuid.test(renovacao?.pagamento_id || ''), 'RPC nao retornou pagamento.')
const ops = await query(db.from('operacoes_grupo_whatsapp')
  .select('id,status,tipo_concessao').eq('pagamento_id', renovacao.pagamento_id)
  .eq('grupo_id', grupoId).eq('acao', 'adicionar'), 'Operacao de renovacao')
exigir(ops.length === 1 && ops[0].status === 'pendente' &&
  ops[0].tipo_concessao === 'renovacao', 'Operacao nao esta pendente.')
const result = spawnSync(process.execPath, ['src/workerInclusaoGrupos.js'], {
  env: {
    ...env, WORKER_INCLUSAO_MODE: 'INTEGRACAO',
    WORKER_INCLUSAO_OPERACAO_ID: ops[0].id,
    WORKER_INTEGRACAO_PARTICIPANTES_INICIAIS: aluno.telefone
  }, stdio: 'inherit'
})
if (result.error) throw result.error
exigir(result.status === 0, 'Worker de inclusao falhou: ' + result.status)
const operacaoFinal = await query(db.from('operacoes_grupo_whatsapp')
  .select('status').eq('id', ops[0].id).single(), 'Operacao final')
exigir(operacaoFinal.status === 'concluida', 'Renovacao nao concluida.')
const periodosRenovados = await query(db.from('periodos_acesso')
  .select('id,inicio_em,termina_em,status').eq('pagamento_id', renovacao.pagamento_id),
  'Periodo renovado')
exigir(periodosRenovados.length === 1, 'Esperado um periodo renovado.')
const periodo = periodosRenovados[0]
exigir(new Date(periodo.inicio_em).getTime() === new Date(periodos[0].termina_em).getTime(),
  'Renovacao nao iniciou no fim do periodo inicial.')
exigir(new Date(periodo.termina_em) > new Date(periodo.inicio_em),
  'Periodo renovado invalido.')
console.log(JSON.stringify({ status: 'aprovado', turmaId, grupoId,
  operacaoRenovacaoId: ops[0].id, periodoInicial: periodos[0],
  periodoRenovado: periodo }, null, 2))
