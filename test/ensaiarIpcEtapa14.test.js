import assert from 'node:assert/strict'
import { execFile } from 'node:child_process'
import { promisify } from 'node:util'
import { fileURLToPath } from 'node:url'
import test from 'node:test'

const executar = promisify(execFile)
const roteiro = fileURLToPath(new URL('../database/admin/ensaiar-ipc-etapa14.mjs', import.meta.url))

for (const modo of ['eof', 'abrupto']) {
  test(`ensaio IPC descarta marcador e fecha listener após ${modo}`, async () => {
    const env = { ...process.env }
    delete env.FORCE_COLOR
    const { stdout, stderr } = await executar(process.execPath, [roteiro, modo], { timeout: 12000, env })
    const [pronto, fim, ...extras] = stdout.trim().split(/\r?\n/).map(linha => JSON.parse(linha))
    const { porta, pid } = pronto
    assert.ok(porta > 0 && porta <= 65535 && pid > 0)
    assert.deepEqual(pronto, { evento: 'pronto', porta, pid, autorizado: 200, negativasLocais: [401, 401] })
    assert.deepEqual(fim, { evento: 'limpo', encerramento: modo })
    assert.deepEqual(extras, [])
    assert.equal(stderr, '')
  })
}
