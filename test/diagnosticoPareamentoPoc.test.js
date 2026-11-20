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

async function setup(save = () => {}, factoryHook = () => {}) {
  const sockets = []
  const logs = []
  const timers = []
  const proc = Object.assign(new EventEmitter(), {
    env: { WA_POC_NUMERO_AUTORIZADO: number, WA_POC_AUTORIZO_VINCULO: 'SIM' }
  })
  const context = createContext({
    process: proc,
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
  return { proc, sockets, logs, timeout: timers[0] }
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
