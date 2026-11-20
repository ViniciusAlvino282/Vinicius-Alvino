import { test } from 'node:test'
import assert from 'node:assert/strict'
import { EventEmitter } from 'node:events'
import { readFile } from 'node:fs/promises'
import { resolve, isAbsolute } from 'node:path'
import { spawnSync } from 'node:child_process'
import { fileURLToPath } from 'node:url'
import vm from 'node:vm'

const { createContext, SourceTextModule, SyntheticModule } = vm
const source = await readFile(new URL('../src/diagnosticoPareamentoPoc.js', import.meta.url), 'utf8')
const number = '5511999999999'
const tick = () => new Promise(setImmediate)
const close = statusCode => ({ connection: 'close', lastDisconnect: { error: { output: { statusCode } } } })
function deferred() {
  let release
  const promise = new Promise(resolve => { release = resolve })
  return { promise, release }
}

async function setup(save = () => {}, factoryHook = () => {}, authorized = number, queryConsent) {
  const sockets = []
  const logs = []
  const timers = []
  const proc = Object.assign(new EventEmitter(), {
    env: {
      WA_POC_NUMERO_AUTORIZADO: authorized,
      WA_POC_AUTORIZO_VINCULO: 'SIM',
      ...(queryConsent && { WA_POC_AUTORIZO_CONSULTA_IDENTIDADE: queryConsent })
    }
  })
  const context = createContext({
    process: proc,
    AbortController,
    console: { log: (...args) => logs.push(args.join(' ')) },
    setTimeout: fn => timers.push(fn),
    clearTimeout: () => {}
  })
  const deps = {
    '@whiskeysockets/baileys': {
      default: () => {
        factoryHook(sockets.length)
        const ev = new EventEmitter()
        const socket = {
          ev, ends: 0, user: { id: number + ':9@s.whatsapp.net' },
          end() {
            this.ends++
            this.onEnd?.()
            ev.emit('connection.update', close(428))
          }
        }
        sockets.push(socket)
        return socket
      },
      useMultiFileAuthState: async () => ({ state: {}, saveCreds: save }),
      fetchLatestBaileysVersion: async () => ({ version: [1, 2, 3] }),
      DisconnectReason: { restartRequired: 515, loggedOut: 401 }
    },
    'qrcode-terminal': { default: { generate() {} } },
    pino: { default: () => ({}) },
    'node:path': { resolve, isAbsolute },
    'node:fs/promises': { mkdir: async () => {} }
  }
  const mod = new SourceTextModule(source, { context })
  await mod.link(name => {
    const entries = Object.entries(deps[name])
    return new SyntheticModule(entries.map(([key]) => key), function () {
      for (const [key, value] of entries) this.setExport(key, value)
    }, { context })
  })
  await mod.evaluate()
  return { proc, sockets, logs, timeout: timers[0], timers }
}

const update = (socket, event) => socket.ev.emit('connection.update', event)
const creds = socket => socket.ev.emit('creds.update')

if (!SourceTextModule) {
  test('diagnóstico de pareamento com dependências simuladas', () => {
    const result = spawnSync(process.execPath, [
      '--experimental-vm-modules',
      '--unhandled-rejections=strict',
      '--test',
      fileURLToPath(import.meta.url)
    ], { encoding: 'utf8' })

    if (result.error) throw result.error
    assert.equal(result.status, 0, result.stdout + result.stderr)
  })
}

const offlineTest = SourceTextModule ? test : () => {}

offlineTest('515 drains successive saves, suppresses duplicate close and stale open', async () => {
  const saves = [deferred(), deferred(), deferred()]
  let count = 0
  const { sockets, proc } = await setup(() => saves[count++].promise)
  const first = sockets[0]
  first.onEnd = () => creds(first)
  creds(first)
  update(first, { connection: 'open' })
  update(first, close(515))
  update(first, close(515))
  await tick()
  creds(first)
  saves[0].release()
  await tick()
  assert.equal(count, 2)
  assert.equal(sockets.length, 1)
  assert.equal(proc.exitCode, undefined)
  saves[1].release()
  await tick()
  assert.equal(count, 3)
  assert.equal(sockets.length, 1)
  saves[2].release()
  await tick()
  assert.equal(first.ends, 1)
  assert.equal(sockets.length, 2)
  creds(first)
  update(first, close(401))
  update(sockets[1], { connection: 'open' })
  await tick()
  assert.equal(count, 3)
  assert.equal(proc.exitCode, 0)
})

offlineTest('401 during a restart wins and drains pending credentials', async () => {
  const save = deferred()
  const { sockets, proc, logs } = await setup(() => save.promise)
  creds(sockets[0])
  update(sockets[0], close(515))
  update(sockets[0], close(401))
  await tick()
  assert.equal(proc.exitCode, undefined)
  save.release()
  await tick()
  assert.equal(sockets.length, 1)
  assert.equal(proc.exitCode, 1)
  assert.ok(logs.some(line => line.includes('(401)')))
})

for (const trigger of ['timeout', 'SIGINT']) {
  offlineTest(trigger + ' during restart closes and drains without reconnecting', async () => {
    const save = deferred()
    const { sockets, proc, timeout } = await setup(() => save.promise)
    creds(sockets[0])
    update(sockets[0], close(515))
    if (trigger === 'timeout') timeout()
    else proc.emit(trigger)
    assert.equal(sockets[0].ends, 1)
    assert.equal(proc.exitCode, undefined)
    save.release()
    await tick()
    assert.equal(sockets.length, 1)
    assert.equal(proc.exitCode, trigger === 'timeout' ? 1 : 130)
  })
}

offlineTest('515 stops after three reconnects', async () => {
  const { sockets, proc } = await setup()
  for (let i = 0; i < 4; i++) {
    update(sockets[i], close(515))
    await tick()
  }
  assert.equal(sockets.length, 4)
  assert.ok(sockets.every(socket => socket.ends === 1))
  assert.equal(proc.exitCode, 1)
})

offlineTest('save failure during shutdown suppresses success', async () => {
  const { sockets, proc, logs } = await setup(async () => { throw Error('disk') })
  sockets[0].onEnd = () => creds(sockets[0])
  update(sockets[0], { connection: 'open' })
  await tick()
  assert.equal(proc.exitCode, 1)
  assert.ok(!logs.some(line => line.includes('Sessao POC autenticada')))
})

offlineTest('factory failure during restart is handled', async () => {
  const { sockets, proc } = await setup(undefined, count => {
    if (count) throw Error('factory')
  })
  update(sockets[0], close(515))
  await tick()
  assert.equal(sockets.length, 1)
  assert.equal(proc.exitCode, 1)
})

offlineTest('rejection during restart aborts without starting a replacement', async () => {
  let rejectSave
  const save = new Promise((_, reject) => { rejectSave = reject })
  const { sockets, proc, logs } = await setup(() => save)
  creds(sockets[0])
  update(sockets[0], close(515))
  await tick()
  rejectSave(Error('disk'))
  await tick()
  assert.equal(proc.exitCode, 1)
  assert.equal(sockets.length, 1)
  assert.equal(sockets[0].ends, 1)
  assert.ok(logs.some(line => line.includes('Falha ao salvar credenciais')))
})

for (const reason of ['restart', 'timeout']) {
  offlineTest('asynchronous credentials emitted during shutdown are saved: ' + reason, async () => {
    const save = deferred()
    let saves = 0
    const { sockets, proc, timeout } = await setup(() => {
      saves++
      return save.promise
    })
    const first = sockets[0]
    first.onEnd = () => queueMicrotask(() => {
      creds(first)
      update(first, { connection: 'open' })
      update(first, close(401))
    })

    if (reason === 'restart') update(first, close(515))
    else timeout()

    await tick()
    assert.equal(saves, 1)
    assert.equal(sockets.length, 1)
    assert.equal(proc.exitCode, undefined)

    save.release()
    await tick()
    assert.equal(first.ends, 1)
    assert.equal(first.ev.listenerCount('creds.update'), 0)
    assert.equal(sockets.length, reason === 'restart' ? 2 : 1)
    assert.equal(proc.exitCode, reason === 'timeout' ? 1 : undefined)
  })
}

offlineTest('Ctrl+C during the final save stops replacement without ending twice', async () => {
  const save = deferred()
  const { sockets, proc } = await setup(() => save.promise)
  const first = sockets[0]
  first.onEnd = () => creds(first)
  update(first, close(515))
  await tick()
  assert.equal(first.ends, 1)

  proc.emit('SIGINT')
  assert.equal(proc.exitCode, undefined)
  save.release()
  await tick()
  assert.equal(sockets.length, 1)
  assert.equal(first.ends, 1)
  assert.equal(proc.exitCode, 130)
})

const otherPn = number.slice(0, -1)
const firstLid = '123456789123456'
const otherLid = '987654321987654'
const cases = [
  {
    label: 'PN mismatch reports both digit counts',
    user: { id: otherPn + ':9@s.whatsapp.net', lid: firstLid + '@lid' },
    code: 2,
    messages: ['id=PN; jid=ausente; lid=LID', 'digitos: sessao=12; autorizado=13']
  },
  {
    label: 'matching digits in a LID cannot authorize the session',
    user: { id: number + ':9@lid', lid: number + '@lid' },
    code: 2,
    messages: ['id=LID; jid=ausente; lid=LID', 'LID=coincidem', 'nenhum PN valido']
  },
  {
    label: 'an explicit PN can authorize and LID divergence is reported separately',
    user: { id: firstLid + '@lid', jid: number + ':9@s.whatsapp.net', lid: otherLid + '@lid' },
    code: 0,
    messages: ['id=LID; jid=PN; lid=LID', 'PN=sem par comparavel; LID=divergem']
  },
  {
    label: 'conflicting PNs reject even when one matches the authorized PN',
    user: { id: number + '@s.whatsapp.net', jid: otherPn + '@s.whatsapp.net' },
    code: 2,
    messages: ['PN=divergem', 'PNs da sessao divergentes']
  },
  {
    label: 'device suffixes do not create a PN conflict',
    user: { id: number + ':9@s.whatsapp.net', jid: number + '@s.whatsapp.net' },
    code: 0,
    messages: ['PN=coincidem']
  },
  {
    label: 'malformed fields and a PN in the LID field cannot authorize',
    user: { id: 'segredo@s.whatsapp.net', jid: 'token@dominio', lid: number + '@s.whatsapp.net' },
    code: 2,
    messages: ['id=PN invalido; jid=dominio nao reconhecido; lid=PN', 'nenhum PN valido']
  }
]

for (const { label, user, code, messages } of cases) {
  offlineTest(label, async () => {
    const { sockets, proc, logs } = await setup()
    const socket = sockets[0]
    socket.user = user
    update(socket, { connection: 'open' })
    await tick()

    assert.equal(proc.exitCode, code)
    assert.equal(socket.ends, 1)
    const output = logs.join('\n')
    for (const message of messages) assert.ok(output.includes(message), output)
    for (const secret of [number, otherPn, firstLid, otherLid, 'segredo', 'token']) {
      assert.ok(!output.includes(secret), output)
    }
  })
}

const pn = '558187654321'
const authorized = '5581987654321'
const pnJid = value => value + '@s.whatsapp.net'

for (const [label, user, expectedNumber, pattern, exitCode = 2] of [
  ['insercao exata apos o DDD', { id: pnJid(pn) }, authorized, 'sim'],
  ['DDD diferente', { id: pnJid(pn) }, '5582987654321', 'nao'],
  ['DDI diferente', { id: pnJid(pn) }, '5681987654321', 'nao'],
  ['DDI estrangeiro em ambos', { id: pnJid('568187654321') }, '5681987654321', 'nao'],
  ['DDD invalido em ambos', { id: pnJid('552387654321') }, '5523987654321', 'nao'],
  ['outro digito divergente', { id: pnJid(pn) }, '5581987654322', 'nao'],
  ['insercao na posicao errada', { id: pnJid(pn) }, '5581897654321', 'nao'],
  ['PN ausente', {}, authorized, 'nao'],
  ['PNs conflitantes', { id: pnJid(pn), jid: pnJid(authorized) }, authorized, 'nao'],
  ['LID isolado', { id: pn + '@lid' }, authorized, 'nao'],
  ['PN exato continua autorizado', { id: pnJid(authorized) }, authorized, 'nao', 0]
]) {
  offlineTest('nono digito: ' + label, async () => {
    const { sockets, proc, logs } = await setup(undefined, undefined, expectedNumber)
    sockets[0].user = user
    update(sockets[0], { connection: 'open' })
    await tick()

    assert.equal(proc.exitCode, exitCode)
    assert.equal(sockets[0].ends, 1)
    assert.deepEqual(
      logs.filter(line => line.startsWith('padrao_nono_digito=')),
      ['padrao_nono_digito=' + pattern]
    )
    for (const value of [...Object.values(user), expectedNumber]) {
      assert.ok(logs.every(line => !line.includes(value.split('@')[0])))
    }
  })
}

const queryUser = { id: pnJid(pn), lid: firstLid + '@lid' }
const match = { exists: true, jid: pnJid(authorized), lid: firstLid + ':4@lid' }

for (const [label, response, classification, reason] of [
  ['same LID', [match], 'correspondente', 'lid_coincide'],
  ['different LID', [{ ...match, lid: otherLid + '@lid' }], 'divergente', 'lid_diferente'],
  ['empty', [], 'inconclusivo', 'resposta_vazia'],
  ['undefined', undefined, 'inconclusivo', 'resposta_vazia'],
  ['missing LID', [{ ...match, lid: undefined }], 'inconclusivo', 'resposta_incompleta'],
  ['bare LID', [{ ...match, lid: firstLid }], 'inconclusivo', 'resposta_incompleta'],
  ['nonboolean exists', [{ ...match, exists: 'true' }], 'inconclusivo', 'resposta_incompleta'],
  ['negative exists', [{ ...match, exists: false }], 'inconclusivo', 'resposta_incompleta'],
  ['different returned PN', [{ ...match, jid: pnJid(pn) }], 'inconclusivo', 'pn_retornado_diferente'],
  ['multiple identical', [match, match], 'inconclusivo', 'respostas_multiplas'],
  ['multiple contradictory', [match, { ...match, lid: otherLid + '@lid' }], 'inconclusivo', 'respostas_multiplas']
]) {
  offlineTest('consulta: ' + label, async () => {
    const { sockets, proc, logs } = await setup(undefined, undefined, authorized, 'SIM')
    const socket = sockets[0]
    const calls = []
    socket.user = queryUser
    socket.onWhatsApp = async (...args) => {
      calls.push(args)
      return response
    }
    update(socket, { connection: 'open' })
    update(socket, { connection: 'open' })
    await tick()

    assert.deepEqual(calls, [[authorized]])
    assert.equal(proc.exitCode, 2)
    assert.equal(socket.ends, 1)
    assert.deepEqual(logs.filter(line => line.startsWith('consulta_identidade=')), [
      'consulta_identidade=' + classification + ' motivo=' + reason
    ])
    for (const secret of [pn, authorized, firstLid, otherLid]) {
      assert.ok(logs.every(line => !line.includes(secret)))
    }
  })
}

for (const [label, user, consent, code, reason] of [
  ['sem consentimento', queryUser, undefined, 2],
  ['consentimento diferente de SIM', queryUser, 'NAO', 2],
  ['PN exato', { id: pnJid(authorized), lid: queryUser.lid }, 'SIM', 0],
  ['sem padrao de nono digito', { id: pnJid(otherPn), lid: queryUser.lid }, 'SIM', 2],
  ['sem LID explicito', { id: pnJid(pn) }, 'SIM', 2, 'lid_sessao_ausente_ou_conflitante'],
  ['LID conflitante', { ...queryUser, jid: otherLid + '@lid' }, 'SIM', 2, 'lid_sessao_ausente_ou_conflitante']
]) {
  offlineTest('consulta bloqueada: ' + label, async () => {
    const { sockets, proc, logs } = await setup(undefined, undefined, authorized, consent)
    let calls = 0
    sockets[0].user = user
    sockets[0].onWhatsApp = () => { calls++ }
    update(sockets[0], { connection: 'open' })
    await tick()
    assert.equal(calls, 0)
    assert.equal(proc.exitCode, code)
    assert.deepEqual(logs.filter(line => line.startsWith('consulta_identidade=')),
      reason ? ['consulta_identidade=inconclusivo motivo=' + reason] : [])
  })
}

for (const scenario of ['erro', 'tempo_limite', 'SIGINT', 'restart']) {
  offlineTest('consulta pendente: ' + scenario, async () => {
    const { sockets, proc, logs, timers } = await setup(undefined, undefined, authorized, 'SIM')
    let rejectQuery
    const pending = new Promise((_, reject) => { rejectQuery = reject })
    const socket = sockets[0]
    socket.user = queryUser
    socket.onWhatsApp = () => pending
    update(socket, { connection: 'open' })
    await tick()

    assert.equal(timers.length, 2)
    if (scenario === 'SIGINT') proc.emit('SIGINT')
    if (scenario === 'restart') update(socket, close(515))
    if (scenario === 'tempo_limite') timers[1]()
    if (scenario === 'erro') rejectQuery(Error('token-secreto'))
    await tick()

    rejectQuery(Error('token-secreto-tardio'))
    await tick()
    const expectedReason = scenario === 'erro' ? 'erro_consulta' : scenario
    assert.deepEqual(logs.filter(line => line.startsWith('consulta_identidade=')),
      ['SIGINT', 'restart'].includes(scenario) ? [] :
        ['consulta_identidade=inconclusivo motivo=' + expectedReason])
    assert.ok(logs.every(line => !line.includes('token-secreto')))
    assert.equal(proc.exitCode, scenario === 'restart' ? undefined : scenario === 'SIGINT' ? 130 : 2)
    assert.equal(sockets.length, scenario === 'restart' ? 2 : 1)
    assert.equal(socket.ends, 1)
  })
}
