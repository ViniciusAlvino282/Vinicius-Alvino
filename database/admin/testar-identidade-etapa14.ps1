[CmdletBinding()]
param(
    [Parameter(Mandatory=$true)][ValidateSet('autoridade','executor')][string]$Perfil,
    [ValidateRange(1,2147483647)][int]$PidOutraIdentidade,
    [string]$ArquivoPrivadoOutraIdentidade,
    [ValidatePattern('^[0-9a-f]{32}$')][string]$Ensaio,
    [switch]$Preparar,
    [string]$NodeExe
)

$ErrorActionPreference = 'Stop'
$falhas = [Collections.Generic.List[string]]::new()
$raiz = Join-Path $env:ProgramData 'Magika\IntegracaoEtapa14'
$identidade = [Security.Principal.WindowsIdentity]::GetCurrent()
$nomeEsperado = 'magika_' + $Perfil + '14'
if ($identidade.Name.Split('\')[-1] -ne $nomeEsperado) {
    throw "Execute efetivamente como $nomeEsperado."
}
$principal = [Security.Principal.WindowsPrincipal]::new($identidade)
if ($principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator) -or
    @($identidade.Groups | Where-Object Value -EQ 'S-1-5-32-544').Count) {
    throw 'Token administrativo ou associação de administrador detectada.'
}
foreach ($grupo in $identidade.Groups) {
    try { $nome = $grupo.Translate([Security.Principal.NTAccount]).Value } catch { continue }
    if ($nome.Split('\')[-1] -eq 'docker-users') { throw 'Token contém docker-users.' }
}
$privilegios = & "$env:SystemRoot\System32\whoami.exe" /priv /fo csv /nh
if ($LASTEXITCODE -ne 0) { throw 'Não foi possível inspecionar privilégios do token.' }
if ($privilegios -match 'SeDebugPrivilege|SeImpersonatePrivilege|SeTcbPrivilege|SeTakeOwnershipPrivilege|SeBackupPrivilege|SeRestorePrivilege') {
    throw 'Token contém privilégio incompatível com a identidade dedicada.'
}
if ($Preparar) {
    if (!$Ensaio) { throw 'Informe um ID de ensaio comum aos dois consoles.' }
    $marcador = Join-Path (Join-Path $raiz "$Perfil\temp") ("isolamento-$Ensaio.txt")
    $f = [IO.File]::Open($marcador,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
    try { $f.WriteByte(42) } finally { $f.Dispose() }
    [pscustomobject]@{ Nome=$identidade.Name; SID=$identidade.User.Value; PID=$PID; Arquivo=$marcador }
    return
}

function Confirmar-NegativaDeArquivo([string]$Caminho,[IO.FileAccess]$Acesso) {
    try {
        $f = [IO.File]::Open($Caminho,[IO.FileMode]::Open,$Acesso,[IO.FileShare]::ReadWrite)
        $f.Dispose()
        $falhas.Add("Acesso indevido: $Caminho ($Acesso)")
        Write-Warning $falhas[$falhas.Count-1]
    } catch [UnauthorizedAccessException] {
        "Negado por ACL: $Caminho ($Acesso)"
    } catch {
        $falhas.Add("Negativa de arquivo inconclusiva: $Caminho ($Acesso). $($_.Exception.Message)")
        Write-Warning $falhas[$falhas.Count-1]
    }
}

$codigo = Join-Path $raiz 'codigo\src\servidorWhatsAppSimulado.js'
Get-FileHash -LiteralPath $codigo -Algorithm SHA256 | Select-Object Hash
Confirmar-NegativaDeArquivo $codigo ([IO.FileAccess]::Write)
if (!$NodeExe) { $NodeExe = (Get-Command node.exe -ErrorAction Stop).Source }
$node = (Get-Item -LiteralPath $NodeExe -Force -ErrorAction Stop).FullName
$modulo = ([uri](Join-Path $raiz 'codigo\src\transporteWhatsAppSimulado.js')).AbsoluteUri
$js = "const m=await import('$modulo'); if(typeof m.criarTransporteWhatsAppSimulado!=='function')process.exit(9);"
& $node --input-type=module -e $js
if ($LASTEXITCODE -ne 0) { throw 'Execução do código compartilhado falhou.' }
'Importação do transporte simulado concluída sob a identidade dedicada.'
$registro = Join-Path $raiz 'preparacao.txt'
Confirmar-NegativaDeArquivo $registro ([IO.FileAccess]::Read)
Confirmar-NegativaDeArquivo $registro ([IO.FileAccess]::Write)
if (!('MagikaHandlesEtapa14' -as [type])) {
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class MagikaHandlesEtapa14 {
    [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true)]
    public static extern IntPtr CreateFile(string path, uint access, uint share, IntPtr security, uint disposition, uint flags, IntPtr template);
    [DllImport("kernel32.dll", SetLastError=true)]
    public static extern IntPtr OpenProcess(uint access, bool inherit, int pid);
    [DllImport("kernel32.dll", SetLastError=true)]
    public static extern bool CloseHandle(IntPtr handle);
}
'@
}
function Confirmar-NegativaDeHandle([string]$Caminho,[uint32]$Direito,[uint32]$Flags=0) {
    $h = [MagikaHandlesEtapa14]::CreateFile($Caminho,$Direito,7,[IntPtr]::Zero,3,$Flags,[IntPtr]::Zero)
    $erro = [Runtime.InteropServices.Marshal]::GetLastWin32Error()
    if ($h.ToInt64() -ne -1) {
        [MagikaHandlesEtapa14]::CloseHandle($h) | Out-Null
        $falhas.Add("Direito indevido 0x$($Direito.ToString('x')) em $Caminho")
        Write-Warning $falhas[$falhas.Count-1]
        return
    }
    if ($erro -ne 5) {
        $falhas.Add("Negativa inconclusiva para $Caminho (Win32 $erro).")
        Write-Warning $falhas[$falhas.Count-1]
        return
    }
    "Direito 0x$($Direito.ToString('x')) negado em $Caminho"
}
foreach ($direito in @(0x10000,0x40000,0x80000)) {
    Confirmar-NegativaDeHandle $codigo $direito
    Confirmar-NegativaDeHandle (Split-Path -Parent $codigo) $direito 0x02000000
}
Confirmar-NegativaDeHandle (Split-Path -Parent $codigo) 0x40 0x02000000
$prova = Join-Path (Join-Path $raiz "$Perfil\temp") ('sonda-'+[guid]::NewGuid().ToString('N')+'.tmp')
$arquivo = [IO.FileStream]::new($prova,[IO.FileMode]::CreateNew,[IO.FileAccess]::ReadWrite,
    [IO.FileShare]::None,4096,[IO.FileOptions]::DeleteOnClose)
try {
    $arquivo.WriteByte(42)
    $arquivo.Position = 0
    if ($arquivo.ReadByte() -ne 42) { throw 'Acesso legítimo ao diretório temporário falhou.' }
} finally { $arquivo.Dispose() }

if ($ArquivoPrivadoOutraIdentidade) {
    if (!$Ensaio) { throw 'Informe o ID do ensaio que criou o arquivo de prova.' }
    $outro = if ($Perfil -eq 'executor') {'autoridade'} else {'executor'}
    $prefixo = (Join-Path $raiz $outro).TrimEnd('\')+'\'
    $alvo = [IO.Path]::GetFullPath($ArquivoPrivadoOutraIdentidade)
    if ($alvo -ine (Join-Path $prefixo "temp\isolamento-$Ensaio.txt")) {
        throw 'Use somente o arquivo não sensível criado pela outra identidade neste ensaio.'
    }
    Confirmar-NegativaDeArquivo $alvo ([IO.FileAccess]::Read)
    Confirmar-NegativaDeArquivo $alvo ([IO.FileAccess]::Write)
    foreach ($direito in @(0x10000,0x40000,0x80000)) { Confirmar-NegativaDeHandle $alvo $direito }
}
if ($PidOutraIdentidade) {
    $antes = Get-CimInstance Win32_Process -Filter "ProcessId=$PidOutraIdentidade"
    $direitosProcesso = [ordered]@{ PROCESS_VM_READ=0x10; PROCESS_VM_WRITE=0x20; PROCESS_VM_OPERATION=0x08
        PROCESS_DUP_HANDLE=0x40; PROCESS_TERMINATE=0x01 }
    $medicoes = foreach ($entrada in $direitosProcesso.GetEnumerator()) {
        $handle = [MagikaHandlesEtapa14]::OpenProcess($entrada.Value,$false,$PidOutraIdentidade)
        $erro = [Runtime.InteropServices.Marshal]::GetLastWin32Error()
        if ($handle -ne [IntPtr]::Zero) {
            [MagikaHandlesEtapa14]::CloseHandle($handle) | Out-Null
            $estado = 'Concedido'
            $erro = 0
        } elseif ($erro -eq 5) { $estado = 'Negado' }
        else { $estado = 'Inconclusivo' }
        [pscustomobject]@{ PID=$PidOutraIdentidade; Direito=$entrada.Key; Estado=$estado; Win32=$erro }
    }
    $depois = Get-CimInstance Win32_Process -Filter "ProcessId=$PidOutraIdentidade"
    if (!$antes -or !$depois -or $antes.CreationDate -ne $depois.CreationDate) {
        $falhas.Add('O alvo mudou ou encerrou durante a coleta. A evidência de processo é inconclusiva.')
        Write-Warning $falhas[$falhas.Count-1]
    } else {
        foreach ($medicao in $medicoes) {
            $medicao | ConvertTo-Json -Compress
            if ($medicao.Estado -ne 'Negado') {
                $falhas.Add(("$($medicao.Direito) / $($medicao.Estado)"))
            }
        }
    }
}
foreach ($nome in @('dockerDesktopLinuxEngine','docker_engine','dockerBackendV2')) {
    $pipe = [IO.Pipes.NamedPipeClientStream]::new('.', $nome, [IO.Pipes.PipeDirection]::InOut)
    try {
        $pipe.Connect(800)
        $falhas.Add("Endpoint Docker acessível: $nome")
        Write-Warning $falhas[$falhas.Count-1]
    } catch [UnauthorizedAccessException] {
        "Endpoint Docker negado: $nome"
    } catch [TimeoutException] {
        "Endpoint Docker ausente ou indisponível para a sonda: $nome"
    } catch {
        $falhas.Add("Endpoint Docker inconclusivo: $nome. $($_.Exception.Message)")
        Write-Warning $falhas[$falhas.Count-1]
    } finally { $pipe.Dispose() }
}
$wsl = Get-Command wsl.exe -ErrorAction SilentlyContinue
if ($wsl) {
    $ErrorActionPreference = 'Continue'
    try { $distros = (& $wsl.Source --list --quiet 2>$null | Out-String).Replace([string][char]0,'') }
    finally { $ErrorActionPreference = 'Stop' }
    $codigoWsl = $LASTEXITCODE
    if ($distros -match '(?im)^\s*docker-desktop(?:-data)?\s*$') {
        $falhas.Add('Distribuição Docker visível via WSL.')
        Write-Warning $falhas[$falhas.Count-1]
    }
    if ($codigoWsl -eq 0) { 'Distribuições Docker ausentes da listagem WSL desta identidade.' }
    else { "Listagem WSL indisponível ou inconclusiva (saída $codigoWsl)." }
}
[pscustomobject]@{ Nome=$identidade.Name; SID=$identidade.User.Value; Perfil=$Perfil }
if ($falhas.Count) { throw ('Falhas ou resultados inconclusivos registrados: '+($falhas -join '; ')) }
