import assert from 'node:assert/strict'
import { spawn, spawnSync } from 'node:child_process'
import { randomBytes, randomUUID } from 'node:crypto'
import { once } from 'node:events'
import { createServer } from 'node:http'
import { test } from 'node:test'
import { fileURLToPath } from 'node:url'

const runner = fileURLToPath(new URL('../database/admin/rodar-simulador-etapa14.mjs', import.meta.url))
const esperadas = ['HTTP 200 com token valido', 'HTTP 401 sem token', 'HTTP 401 com token invalido']

test('executor exige exatamente HTTP 200/401/401 e falha em qualquer resposta divergente', async () => {
  for (const [status, quantidade] of [
    [[200, 401, 401], 3],
    [[201, 401, 401], 1],
    [[200, 200, 401], 2],
    [[200, 401, 200], 3]
  ]) {
    const token = randomBytes(32).toString('hex')
    const execucaoId = randomUUID()
    const chamadas = []
    const servidor = createServer((req, res) => {
      chamadas.push(req.headers.authorization)
      res.writeHead(status[chamadas.length - 1], { 'content-type': 'application/json' })
      res.end('{"disponivel":true}')
    })
    servidor.listen(0, '127.0.0.1')
    await once(servidor, 'listening')
    try {
      const filho = spawn(process.execPath, [runner, 'executor'], { timeout: 15000 })
      let saida = ''
      filho.stdout.on('data', trecho => { saida += trecho })
      filho.stderr.resume()
      const valores = { token, execucaoId, porta: servidor.address().port, expiraEm: Date.now() + 30000 }
      filho.stdin.end(Buffer.from(JSON.stringify(valores)).toString('base64') + '\n')
      const [codigo, sinal] = await once(filho, 'close')
      const sucesso = status.join(',') === '200,401,401'
      assert.deepEqual([codigo, sinal], [sucesso ? 0 : 1, null])
      assert.equal(chamadas.length, quantidade)
      assert.equal(chamadas[0] === 'Bearer ' + token, true)
      if (quantidade >= 2) assert.equal(chamadas[1], undefined)
      if (quantidade === 3) {
        assert.match(chamadas[2], /^Bearer [a-f0-9]{64}$/)
        assert.equal(chamadas[2] === chamadas[0], false)
      }
      assert.equal(saida.includes(token), false)
      if (sucesso) assert.deepEqual(saida.trim().split(/\r?\n/), esperadas)
      else assert.match(saida, /FALHA=http_executor:sem_codigo/)
    } finally {
      await new Promise(resolve => servidor.close(resolve))
    }
  }
})

test('launcher Windows exige a evidencia completa e exibe somente registros previstos', {
  skip: process.platform !== 'win32'
}, () => {
  const script = `
$ErrorActionPreference = 'Stop'
$tokens = $null; $erros = $null
$ast = [Management.Automation.Language.Parser]::ParseFile(
    (Join-Path (Get-Location) 'database/admin/rodar-simulador-etapa14.ps1'),[ref]$tokens,[ref]$erros)
if ($erros.Count) { throw 'Launcher com sintaxe invalida.' }
$funcao = $ast.Find({
    param($no)
    $no -is [Management.Automation.Language.FunctionDefinitionAst] -and $no.Name -eq 'Write-EvidenciaHttpExecutor'
},$false)
if (!$funcao) { throw 'Auditoria HTTP ausente.' }
. ([scriptblock]::Create($funcao.Extent.Text))
$inicio = [Diagnostics.ProcessStartInfo]::new('cmd.exe','/D /C echo HTTP 200 com token valido&echo HTTP 401 sem token&echo HTTP 401 com token invalido')
$inicio.UseShellExecute = $false
$inicio.CreateNoWindow = $true
$inicio.RedirectStandardOutput = $true
$p = [Diagnostics.Process]::Start($inicio)
try {
    $saida = $p.StandardOutput.ReadToEndAsync()
    if (!$p.WaitForExit(3000) -or !$saida.Wait(1000) -or $p.ExitCode -ne 0) { throw 'Captura de stdout falhou.' }
    if (!(Write-EvidenciaHttpExecutor $saida.Result)) { throw 'Evidencia completa recusada.' }
    if (Write-EvidenciaHttpExecutor ('HTTP 200 com token valido' + [char]10 + 'fixture-privada')) {
        throw 'Evidencia parcial aceita.'
    }
} finally { $p.Dispose() }
`
  const r = spawnSync('powershell.exe', [
    '-NoProfile', '-EncodedCommand', Buffer.from(script, 'utf16le').toString('base64')
  ], {
    cwd: fileURLToPath(new URL('../', import.meta.url)), encoding: 'utf8', timeout: 15000, windowsHide: true
  })
  assert.ifError(r.error)
  assert.equal(r.status, 0, r.stderr)
  assert.deepEqual(r.stdout.trim().split(/\r?\n/), [...esperadas, esperadas[0]])
  assert.equal(r.stdout.includes('fixture-privada'), false)
})
