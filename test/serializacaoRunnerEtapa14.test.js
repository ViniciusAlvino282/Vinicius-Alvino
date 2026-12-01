import assert from 'node:assert/strict'
import { spawnSync } from 'node:child_process'
import { test } from 'node:test'
import { fileURLToPath } from 'node:url'

test('serializa o login lido pelo Read-Host no Windows PowerShell 5.1', {
  skip: process.platform !== 'win32'
}, () => {
  const raiz = fileURLToPath(new URL('../', import.meta.url))
  const script = `
$ErrorActionPreference = 'Stop'
if ($PSVersionTable.PSEdition -ne 'Desktop' -or $PSVersionTable.PSVersion.ToString() -notlike '5.1.*') {
    throw 'O teste requer Windows PowerShell 5.1.'
}
$tokens = $null
$erros = $null
$ast = [Management.Automation.Language.Parser]::ParseFile(
    (Join-Path (Get-Location) 'database/admin/rodar-simulador-etapa14.ps1'),[ref]$tokens,[ref]$erros)
if ($erros.Count) { throw 'Launcher com sintaxe invalida.' }
$funcao = $ast.Find({
    param($no)
    $no -is [Management.Automation.Language.FunctionDefinitionAst] -and $no.Name -eq 'New-ConfiguracaoJson'
},$false)
if (!$funcao) { throw 'Serializador do launcher ausente.' }
. ([scriptblock]::Create($funcao.Extent.Text))

Add-Type -AssemblyName System.Web.Extensions
$usuario = Read-Host 'Login sintetico'
$config = @{
    execucaoId = [guid]::NewGuid().ToString()
    token = 'a' * 64
    expiraEm = [long]1893456000123
    banco = 'magika_adaptador_b178e92c'
    usuario = $usuario
    senha = 'fixture somente' | Write-Output
    porta = 49152
}
$antigo = [Web.Script.Serialization.JavaScriptSerializer]::new()
try {
    $null = $antigo.Serialize(@{ usuario = $config.usuario })
    throw 'O defeito original nao foi reproduzido.'
} catch {
    if ($_.Exception.ToString() -notmatch 'PSParameterizedProperty') { throw }
}

if ($usuario.PSObject.Members['Chars'] -isnot [Management.Automation.PSParameterizedProperty]) {
    throw 'Propriedade indexada da fixture ausente.'
}

foreach ($perfil in 'autoridade','executor') {
    $json = New-ConfiguracaoJson $perfil $config
    $dados = $antigo.DeserializeObject($json)
    if ($dados.execucaoId -cne $config.execucaoId -or $dados.token -cne $config.token -or
        $dados.expiraEm -isnot [long] -or $dados.expiraEm -ne $config.expiraEm) {
        throw 'Campos comuns ou tipos incompativeis.'
    }
    if ($perfil -eq 'autoridade') {
        if ($dados.Count -ne 6 -or $dados.usuario -cne 'magika_login_fixture' -or
            $dados.banco -cne $config.banco -or $dados.senha -cne $config.senha) {
            throw 'Contrato JSON da autoridade incorreto.'
        }
    } elseif ($dados.Count -ne 4 -or $dados.porta -isnot [int] -or $dados.porta -ne $config.porta) {
        throw 'Contrato JSON do executor incorreto.'
    }
}
Write-Output 'SERIALIZACAO_OK'
`
  const resultado = spawnSync('powershell.exe', [
    '-NoProfile', '-EncodedCommand', Buffer.from(script, 'utf16le').toString('base64')
  ], {
    cwd: raiz,
    input: 'magika_login_fixture\r\n',
    encoding: 'utf8',
    timeout: 15000,
    windowsHide: true
  })
  assert.ifError(resultado.error)
  assert.equal(resultado.status, 0, resultado.stderr)
  assert.match(resultado.stdout, /SERIALIZACAO_OK/)
})
