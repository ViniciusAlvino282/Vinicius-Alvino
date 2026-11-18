import test from 'node:test'
import assert from 'node:assert/strict'
import { readFile } from 'node:fs/promises'

const migration = await readFile(new URL('../database/migrations/20261117220000_criacao_grupo_whatsapp_por_turma.sql', import.meta.url), 'utf8')

test('migration declara as RPCs usadas pelo repositorio com assinaturas esperadas', () => {
  const contratos = [
    ['reservar_criacao_grupo_whatsapp', 'p_turma_id uuid', 'p_worker_id uuid', 'p_lease_segundos integer'],
    ['validar_primeiro_aluno_criacao_grupo_whatsapp', 'p_operacao_id uuid', 'p_worker_id uuid', 'p_lease_token uuid'],
    ['marcar_inicio_criacao_grupo_whatsapp', 'p_operacao_id uuid', 'p_worker_id uuid', 'p_lease_token uuid'],
    ['registrar_grupo_criado_whatsapp', 'p_operacao_id uuid', 'p_worker_id uuid', 'p_lease_token uuid', 'p_whatsapp_group_jid text'],
    ['marcar_falha_criacao_grupo_whatsapp', 'p_operacao_id uuid', 'p_worker_id uuid', 'p_lease_token uuid', 'p_motivo text'],
    ['marcar_indeterminada_criacao_grupo_whatsapp', 'p_operacao_id uuid', 'p_worker_id uuid', 'p_lease_token uuid', 'p_motivo text', 'p_whatsapp_group_jid text'],
    ['confirmar_criacao_grupo_whatsapp', 'p_operacao_id uuid', 'p_worker_id uuid', 'p_lease_token uuid', 'p_resultado jsonb']
  ]
  for (const contrato of contratos) {
    const [nome, ...parametros] = contrato
    const inicio = migration.indexOf('create or replace function public.' + nome + '(')
    assert.notEqual(inicio, -1, 'RPC ausente: ' + nome)
    const fim = migration.indexOf('$function$;', inicio)
    const trecho = migration.slice(inicio, fim)
    for (const parametro of parametros) assert.ok(trecho.includes(parametro), nome + ': parametro ausente ' + parametro)
  }
})

test('RPCs administrativas revogam PUBLIC/anon/authenticated e concedem service_role', () => {
  const nomes = [
    'reservar_criacao_grupo_whatsapp', 'validar_primeiro_aluno_criacao_grupo_whatsapp',
    'marcar_inicio_criacao_grupo_whatsapp', 'registrar_grupo_criado_whatsapp',
    'marcar_falha_criacao_grupo_whatsapp', 'marcar_indeterminada_criacao_grupo_whatsapp',
    'confirmar_criacao_grupo_whatsapp', 'reconciliar_criacao_grupo_whatsapp'
  ]
  for (const nome of nomes) {
    assert.ok(migration.includes('revoke all on function public.' + nome + '('), 'REVOKE ausente: ' + nome)
    const inicio = migration.indexOf('grant execute on function public.' + nome + '(')
    assert.notEqual(inicio, -1, 'GRANT ausente: ' + nome)
    const fim = migration.indexOf(';', inicio)
    assert.match(migration.slice(inicio, fim), /to service_role/i)
  }
})

test('migration protege fila e vinculos ativos com RLS e indices unicos parciais', () => {
  assert.match(migration, /alter table public\.operacoes_criacao_grupo_whatsapp enable row level security/i)
  assert.match(migration, /operacoes_criacao_grupo_whatsapp_ativa_uidx[\s\S]*?where status in \('processando', 'grupo_criado', 'indeterminada'\)/i)
  assert.match(migration, /turmas_grupos_whatsapp_uma_ativa_por_turma_uidx[\s\S]*?where ativo = true/i)
})