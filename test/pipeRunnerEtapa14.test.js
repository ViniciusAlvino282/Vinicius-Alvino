import assert from 'node:assert/strict'
import { spawnSync } from 'node:child_process'
import { test } from 'node:test'
import { fileURLToPath } from 'node:url'

test('pipe local exige ReadAttributes e conserva ACEs separadas por SID', {
  skip: process.platform !== 'win32'
}, () => {
  const script = `
$ErrorActionPreference = 'Stop'
$tokens = $null; $erros = $null
$ast = [Management.Automation.Language.Parser]::ParseFile(
    (Join-Path (Get-Location) 'database/admin/rodar-simulador-etapa14.ps1'),[ref]$tokens,[ref]$erros)
if ($erros.Count) { throw 'Launcher com sintaxe invalida.' }
foreach ($nome in 'Get-DireitosLeituraPipe','Assert-AclPipe','New-CanalEtapa14','Connect-CanalEtapa14','Read-CanalEtapa14') {
    $funcao = $ast.Find({
        param($no)
        $no -is [Management.Automation.Language.FunctionDefinitionAst] -and $no.Name -eq $nome
    },$false)
    if (!$funcao) { throw 'Funcao de IPC ausente.' }
    . ([scriptblock]::Create($funcao.Extent.Text))
}
$atual = [Security.Principal.WindowsIdentity]::GetCurrent().User
$outro = [Security.Principal.SecurityIdentifier]::new('S-1-5-21-404014-505014-606014-1001')
$nome = 'magika-ipc-regressao-' + [guid]::NewGuid().ToString('N')
$servidor = New-CanalEtapa14 $nome $atual $outro
try {
    Assert-AclPipe $servidor $atual $outro
    try {
        Assert-AclPipe $servidor $atual ([Security.Principal.SecurityIdentifier]::new('S-1-5-21-404014-505014-606014-1002'))
        throw 'Auditoria aceitou um executor fora da ACL.'
    } catch {
        if ($_.Exception.Message -ne 'Regra do pipe divergente.') { throw }
    }
    $ace = @($servidor.GetAccessControl().Access | Where-Object { $_.PipeAccessRights -eq (Get-DireitosLeituraPipe) })
    if ($ace.Count -ne 1 -or ($ace[0].PipeAccessRights -band [IO.Pipes.PipeAccessRights]'WriteData, CreateNewInstance, ChangePermissions')) {
        throw 'Direitos do executor divergentes.'
    }
} finally { $servidor.Dispose() }

$antes = [IO.Pipes.PipeAccessRights]'ReadData, ReadPermissions, Synchronize'
$depois = Get-DireitosLeituraPipe
foreach ($direitos in $antes,$depois) {
    $nome = 'magika-ipc-regressao-' + [guid]::NewGuid().ToString('N')
    $acl = [IO.Pipes.PipeSecurity]::new()
    $acl.SetOwner($atual)
    $acl.SetAccessRuleProtection($true,$false)
    $acl.AddAccessRule([IO.Pipes.PipeAccessRule]::new($atual,[IO.Pipes.PipeAccessRights]::FullControl,'Allow'))
    $servidor = [IO.Pipes.NamedPipeServerStream]::new($nome,'Out',1,'Byte','Asynchronous',0,4096,$acl,'None','ChangePermissions')
    $cliente = $null
    try {
        # Restrict the client mask after creating the server handle, even though this test has only one token.
        $restrita = $servidor.GetAccessControl()
        $restrita.SetAccessRule([IO.Pipes.PipeAccessRule]::new($atual,$direitos,'Allow'))
        $servidor.SetAccessControl($restrita)
        if ($direitos -eq $antes) {
            $cliente = [IO.Pipes.NamedPipeClientStream]::new('.',$nome,$antes,'Asynchronous','Identification','None')
            try {
                $cliente.Connect(500)
                throw 'A mascara antiga deveria falhar.'
            } catch {
                if ($_.Exception.GetBaseException() -isnot [UnauthorizedAccessException]) { throw }
            }
        } else {
            $espera = $servidor.WaitForConnectionAsync()
            $cliente = Connect-CanalEtapa14 $nome 500
            if (!$espera.Wait(500)) { throw 'Pipe nao conectou.' }
            $enviado = [byte[]]::new(42)
            $enviado[0] = 42
            if (!$servidor.WriteAsync($enviado,0,$enviado.Length).Wait(500)) { throw 'Escrita excedeu o prazo.' }
            $recebido = [byte[]]::new(42)
            Read-CanalEtapa14 $cliente $recebido
            if ($recebido[0] -ne 42) { throw 'Controle IPC incorreto.' }
        }
    } finally {
        if ($cliente) { $cliente.Dispose() }
        $servidor.Dispose()
    }
}
Write-Output 'IPC_REGRESSAO_OK'
`
  const resultado = spawnSync('powershell.exe', [
    '-NoProfile', '-EncodedCommand', Buffer.from(script, 'utf16le').toString('base64')
  ], {
    cwd: fileURLToPath(new URL('../', import.meta.url)),
    encoding: 'utf8',
    timeout: 15000,
    windowsHide: true
  })
  assert.ifError(resultado.error)
  assert.equal(resultado.status, 0, resultado.stderr)
  assert.match(resultado.stdout, /IPC_REGRESSAO_OK/)
})
