import test from 'node:test'
import assert from 'node:assert/strict'
import { readFile } from 'node:fs/promises'
import { isAbsolute, resolve } from 'node:path'
import { runInNewContext } from 'node:vm'
import { createBaileysGroupAdapter } from '../src/baileysGrupos.js'
import { transicionarMutacao } from '../src/mutacaoWhatsApp.js'
import { idsLoteParticipantes } from '../src/loteParticipantesWhatsApp.js'
import * as diagnostico from '../src/diagnosticoInclusaoBaileys.js'

const grupo = '120363000000001111@g.us'
const telefone = '5581923456789'
const pn = telefone + '@s.whatsapp.net'
const lid = '111222333444555@lid'
const segredo = 'token-sintetico-privado'
const bot = '5581987654321@s.whatsapp.net'
const sucesso = [{ status: '200', jid: lid, content: { attrs: { jid: lid, token: segredo } } }]
const rejeicao = Object.assign(new Error('bad-request'), { isBoom: true, data: 400 })

const codigoWorker = await readFile(new URL('../src/workerInclusaoGrupos.js', import.meta.url), 'utf8')
const funcoes = codigoWorker.slice(
  codigoWorker.indexOf('async function prepararInclusao('),
  codigoWorker.indexOf('function encerrar()')
)

const uuidAlvo = 'aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee'
const uuidOutro = '11111111-2222-4333-8444-555555555555'

function fixture({ erroClaim, idRetornado = uuidAlvo, falhaConexao, leaseExpirado, modo = 'lid', presente = false, retorno = sucesso, erro, falhaAntes, incluir = true, elegivel = true, decisoesRenovacao, consumirCompensacoes = false, botAdmin = true } = {}) {
  const chamadas = []
  const finais = []
  const confirmacoes = []
  const logs = []
  const operacoes = {
    [uuidAlvo]: {
      operacao_id: idRetornado, aluno_id: 'aluno-teste', grupo_id: 'grupo-teste',
      ...(decisoesRenovacao && { tipo_concessao: 'renovacao' }),
      lease_token: 'lease-teste', lease_expires_at: new Date(Date.now() + (leaseExpirado ? -60000 : 60000)).toISOString()
    },
    [uuidOutro]: { operacao_id: uuidOutro, lease_token: 'lease-do-outro' }
  }
  const op = operacoes[uuidAlvo]
  const ordem = []
  const participantes = [{ id: bot, admin: botAdmin ? 'admin' : null }]
  if (presente) participantes.push({ id: lid, phoneNumber: pn })

  const sock = {
    user: { id: bot },
    async groupMetadata(jid) {
      assert.equal(jid, grupo)
      if (falhaAntes) throw falhaAntes
      return { id: grupo, addressingMode: modo, participants: [...participantes] }
    },
    async onWhatsApp(numero) {
      assert.equal(numero, telefone)
      return [{ exists: true, jid: pn, lid }]
    },
    async groupParticipantsUpdate(jid, ids, acao) {
      chamadas.push({ jid, ids, acao })
      if (erro) throw erro
      if (incluir) participantes.push({ id: ids[0], phoneNumber: pn })
      return retorno
    }
  }
  const wa = {
    isOpen: () => true,
    socket: () => sock,
    start: () => ordem.push('conectar'),
    waitOpen: async () => { if (falhaConexao) throw falhaConexao }
  }
  const adapter = createBaileysGroupAdapter(wa)
  const { processarOperacao, cicloUnico } = runInNewContext(
    funcoes + '\n({ processarOperacao, cicloUnico })',
    {
      ...diagnostico, transicionarMutacao, consumirCompensacoes,
      wa, adapter, encerrando: false, operacaoId: uuidAlvo, workerId: 'worker-teste',
      criarJidTelefone: () => pn,
      mascararIdentificador: () => '[mascarado]',
      console: { log: (...args) => logs.push(args.join(' ')), error: (...args) => logs.push(args.join(' ')) },
      validarBancoAntesDaInclusao: async () => ({ valido: true, grupoJid: grupo, telefone, jid: pn }),
      finalizarOperacao: async (_, status, motivo, resultado) => finais.push({ status, motivo, resultado }),
      confirmarInclusao: async (_, resultado) => {
        confirmacoes.push(resultado)
        return { inicio_em: 'inicio', termina_em: 'fim' }
      },
      rpc: async (nome, params) => {
        if (nome === 'transicionar_mutacao_whatsapp') return true
        if (nome === 'validar_renovacao_antes_mutacao_whatsapp') {
          ordem.push('validar_renovacao')
          assert.equal(params.p_operacao_id, uuidAlvo)
          return { autorizada: decisoesRenovacao.shift(), valida_ate: new Date(Date.now() + 60000).toISOString() }
        }
        ordem.push('reivindicar')
        assert.equal(nome, 'reivindicar_inclusao_especifica_grupo_whatsapp')
        assert.equal(params.p_operacao_id, uuidAlvo)
        assert.equal(params.p_lease_segundos, 240)
        if (erroClaim) throw erroClaim
        return elegivel ? [operacoes[params.p_operacao_id]] : []
      }
    }
  )
  return { adapter, chamadas, finais, confirmacoes, logs, ordem, executar: () => processarOperacao(op), cicloUnico }
}

for (const modo of ['lid', 'pn']) {
  test('envia o PN comprovado para adicionar em grupo no modo ' + modo, async () => {
    const { adapter, chamadas } = fixture({ modo })
    let iniciou = false
    await adapter.adicionarParticipante(grupo, pn, { onMutationStart: () => { iniciou = true } })
    assert.equal(iniciou, true)
    assert.deepEqual(chamadas, [{ jid: grupo, ids: [pn], acao: 'add' }])
  })
}

test('modo desconhecido bloqueia antes da mutacao', async () => {
  const { adapter, chamadas } = fixture({ modo: 'inesperado' })
  await assert.rejects(adapter.adicionarParticipante(grupo, pn), /endereçamento/)
  assert.equal(chamadas.length, 0)
})

test('participante presente e confirmado sem mutacao', async () => {
  const ctx = fixture({ presente: true })
  await ctx.executar()
  assert.equal(ctx.chamadas.length, 0)
  assert.equal(ctx.confirmacoes.length, 1)
  assert.equal(ctx.confirmacoes[0].membro_ja_estava_no_grupo, true)
})

test('ausente, status 200 e consulta posterior comprovam inclusao', async () => {
  const ctx = fixture()
  await ctx.executar()
  assert.equal(ctx.chamadas.length, 1)
  assert.equal(ctx.confirmacoes.length, 1)
  assert.equal(ctx.confirmacoes[0].consulta_posterior_confirmada, true)
  assert.ok(!ctx.logs.join('\n').includes(segredo))
  assert.ok(!ctx.logs.join('\n').includes(lid))
})

for (const [label, options, etapa] of [
  ['bad-request', { erro: rejeicao }, 'groupParticipantsUpdate'],
  ['retorno ambiguo', { retorno: [sucesso[0], sucesso[0]] }, 'validacao_retorno'],
  ['retorno inesperado', { retorno: { token: segredo } }, 'validacao_retorno'],
  ['rejeicao por participante', { retorno: [{ status: '403' }] }, 'validacao_retorno'],
  ['200 sem presenca confirmada', { incluir: false }, 'consulta_posterior']
]) {
  test(label + ' preserva indeterminada sem novo envio', async () => {
    const ctx = fixture(options)
    await ctx.executar()
    assert.equal(ctx.chamadas.length, 1)
    assert.equal(ctx.confirmacoes.length, 0)
    assert.equal(ctx.finais.length, 1)
    assert.equal(ctx.finais[0].status, 'indeterminada')
    assert.equal(ctx.finais[0].resultado.diagnostico_erro.etapa, etapa)
    if (options.erro) {
      assert.match(ctx.finais[0].motivo, /groupParticipantsUpdate.*bad_request.*400/)
      assert.equal(ctx.finais[0].resultado.diagnostico_erro.codigo_whatsapp, 400)
      assert.equal(ctx.finais[0].resultado.diagnostico_erro.categoria, 'bad_request')
      assert.equal(ctx.finais[0].resultado.diagnostico_erro.modo_enderecamento, 'lid')
    }
    assert.match(ctx.finais[0].motivo, new RegExp(etapa))
    assert.ok(!JSON.stringify(ctx.finais).includes(segredo))
    assert.ok(!ctx.logs.join('\n').includes(segredo))
  })
}

test('falha antes da mutacao sem vazar a mensagem bruta', async () => {
  const ctx = fixture({ falhaAntes: new Error(segredo) })
  await ctx.executar()
  assert.equal(ctx.chamadas.length, 0)
  assert.equal(ctx.finais[0].status, 'falha')
  assert.equal(ctx.finais[0].resultado.diagnostico_erro.etapa, 'antes_da_mutacao')
  assert.ok(!ctx.logs.join('\n').includes(segredo))
})

test('RPC sem lease elegivel nao dispara a inclusao', async () => {
  const ctx = fixture({ elegivel: false })
  await ctx.cicloUnico()
  assert.equal(ctx.chamadas.length, 0)
  assert.equal(ctx.finais.length, 0)
})

test('resumo de erro aceita apenas categorias fixas e codigo numerico Boom', () => {
  for (const data of [403, '403']) {
    assert.deepEqual(diagnostico.resumirErroInclusao({
      message: 'bad-request', isBoom: true, data, token: segredo
    }), { categoria: 'bad_request', codigo_whatsapp: 403 })
  }
  for (const data of [segredo, pn, { code: 403, token: segredo }, '403 ' + segredo, '0x193', 999, 400.5]) {
    assert.deepEqual(diagnostico.resumirErroInclusao({
      message: segredo, isBoom: true, data
    }), { categoria: 'erro_sem_classificacao', codigo_whatsapp: null })
  }
  assert.equal(diagnostico.resumirErroInclusao({ data: 403 }).codigo_whatsapp, null)
})

const configuracaoWorker = codigoWorker.slice(
  codigoWorker.indexOf('const env ='),
  codigoWorker.indexOf('let supabase')
)

function lerConfiguracao(env) {
  return runInNewContext(configuracaoWorker + '\noperacaoId', {
    entradaDireta: true,
    process: { env, exit: () => { throw Error('execucao_bloqueada') } },
    randomUUID: () => 'worker-teste',
    isAbsolute,
    idsLoteParticipantes,
    console: { error(mensagem) { throw Error(mensagem) } }
  })
}

test('UUID ausente ou invalido mantem bloqueio inicial em PRODUCAO', () => {
  for (const value of [undefined, 'nao-e-uuid']) {
    assert.throws(() => lerConfiguracao({
      WORKER_INCLUSAO_MODE: 'PRODUCAO', WORKER_INCLUSAO_OPERACAO_ID: value
    }), /WORKER_INCLUSAO_OPERACAO_ID/)
  }
})

test('SIMULACAO nao depende de um UUID operacional', () => {
  assert.equal(lerConfiguracao({ WORKER_INCLUSAO_MODE: 'SIMULACAO' }), '')
})

test('UUID valido em maiusculas e normalizado antes da RPC', () => {
  assert.equal(lerConfiguracao({
    WORKER_INCLUSAO_MODE: 'PRODUCAO',
    WORKER_INCLUSAO_OPERACAO_ID: uuidAlvo.toUpperCase(),
    WORKER_INCLUSAO_CONFIRMA_ADICAO: 'SIM',
    WORKER_CONFIRMA_PRODUCAO: 'SIM',
    WA_PESSOAL_AUTORIZADO: 'SIM',
    WA_AUTH_DIR: resolve('sessao-simulada')
  }), uuidAlvo)
})

test('com outro item pendente, executa so o UUID reservado e conecta depois da RPC', async () => {
  const ctx = fixture()
  await ctx.cicloUnico()
  assert.deepEqual(ctx.ordem, ['reivindicar', 'conectar'])
  assert.equal(ctx.chamadas.length, 1)
})

for (const [label, options, erro] of [
  ['alvo inexistente', { erroClaim: Error('nao_encontrada') }, /nao_encontrada/],
  ['alvo inelegivel', { elegivel: false }],
  ['RPC devolve outra operacao', { idRetornado: uuidOutro }, /não corresponde/]
]) {
  test(label + ' nao conecta nem muda outra operacao', async () => {
    const ctx = fixture(options)
    if (erro) await assert.rejects(ctx.cicloUnico(), erro)
    else await ctx.cicloUnico()
    assert.deepEqual(ctx.ordem, ['reivindicar'])
    assert.equal(ctx.chamadas.length, 0)
    assert.equal(ctx.finais.length, 0)
  })
}

test('falha de abertura finaliza antes de mutacao', async () => {
  const ctx = fixture({ falhaConexao: Error('rede') })
  await assert.rejects(ctx.cicloUnico(), /rede/)
  assert.equal(ctx.chamadas.length, 0)
  assert.equal(ctx.finais[0].status, 'falha')
  assert.equal(ctx.finais[0].resultado.chamada_externa_iniciada, false)
})

test('lease vencido antes do envio bloqueia mutacao', async () => {
  const ctx = fixture({ leaseExpirado: true })
  await ctx.cicloUnico()
  assert.equal(ctx.chamadas.length, 0)
  assert.equal(ctx.finais[0].resultado.chamada_externa_iniciada, false)
})

test('renovacao bloqueada no preflight imediatamente anterior ao envio nao sofre retry', async () => {
  const ctx = fixture({ decisoesRenovacao: [true, false] })
  await ctx.executar()
  assert.deepEqual(ctx.ordem, ['validar_renovacao', 'validar_renovacao'])
  assert.equal(ctx.chamadas.length, 0)
  assert.equal(ctx.finais.length, 0)
  assert.equal(ctx.confirmacoes.length, 0)
})

test('compensacao automatica com bot sem admin nao confirma nem muta mesmo se presente', async () => {
  const ctx = fixture({ consumirCompensacoes: true, botAdmin: false, presente: true })
  await ctx.executar()
  assert.equal(ctx.chamadas.length, 0)
  assert.equal(ctx.confirmacoes.length, 0)
  assert.equal(ctx.finais[0].resultado.exige_analise_administrativa, true)
})

test('compensacao automatica com ausencia em lista incomparavel nao muta', async () => {
  const ctx = fixture({ consumirCompensacoes: true })
  await ctx.executar()
  assert.equal(ctx.chamadas.length, 0)
  assert.equal(ctx.confirmacoes.length, 0)
  assert.equal(ctx.finais[0].resultado.exige_analise_administrativa, true)
})
