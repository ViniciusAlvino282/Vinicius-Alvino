[CmdletBinding()]
param([string]$Codigo, [string]$Temporario, [switch]$VerificarLocal)
$ErrorActionPreference = 'Stop'
$raizDados = [Environment]::GetFolderPath([Environment+SpecialFolder]::CommonApplicationData)
if (!$raizDados) { throw 'CommonApplicationData indisponivel no console.' }
if (!$Codigo -or !$Temporario) {
    $conta = [Security.Principal.WindowsIdentity]::GetCurrent().Name.Split('\')[-1]
    $perfil = switch ($conta) { magika_autoridade14 {'autoridade'} magika_executor14 {'executor'} default {throw 'Conta inesperada.'} }
    $base = Join-Path $raizDados 'Magika\IntegracaoEtapa14'
    $Codigo = Join-Path $base 'codigo\ipc-protegido-v2\database\admin'
    $Temporario = Join-Path $base "$perfil\temp"
}
$Codigo = (Resolve-Path -LiteralPath $Codigo).Path
$Temporario = (Resolve-Path -LiteralPath $Temporario).Path
if ($VerificarLocal) {
    . (Join-Path $Codigo 'observar-processo-ipc-etapa14.ps1')
    foreach ($perfil in 'autoridade','executor') {
        $esperado = Join-Path $raizDados "Magika\IntegracaoEtapa14\$perfil\temp"
        if ((Get-TemporarioIpcEtapa14 $raizDados $perfil) -ine $esperado) { throw 'Perfil local divergente.' }
    }
    $rejeitou = $false
    try { $null = Get-TemporarioIpcEtapa14 'Magika' 'autoridade' } catch { $rejeitou = $true }
    if (!$rejeitou) { throw 'Raiz relativa aceita.' }
}
$arquivo = Join-Path $Temporario ("sonda-bootstrap-" + [guid]::NewGuid().ToString('N') + ".ps1")
$script = @'
param([string]$Codigo,[string]$RaizEsperada)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
function Medir([scriptblock]$Acao) {
    try { [ordered]@{ ok=$true; valor=(& $Acao) } }
    catch {
        $erro = $_.Exception.GetBaseException()
        [ordered]@{ ok=$false; tipo=$erro.GetType().Name; hresult=$erro.HResult }
    }
}
$common = Medir { [Environment]::GetFolderPath([Environment+SpecialFolder]::CommonApplicationData) }
$fonte = Medir {
    $texto = [IO.File]::ReadAllText((Join-Path $Codigo 'iniciar-node-protegido-etapa14.ps1'))
    $bloco = [regex]::Match($texto,"(?ms)^\x24fonte = @'\r?\n(.*?)\r?\n'@")
    if (!$bloco.Success) { throw 'Fonte nativa ausente.' }
    $script:nativo = $bloco.Groups[1].Value + [Environment]::NewLine +
        [IO.File]::ReadAllText((Join-Path $Codigo 'ipc-protegido-etapa14.cs'))
    $true
}
$suite = [ordered]@{
    politicaProcess=(Get-ExecutionPolicy -Scope Process).ToString()
    politicaEfetiva=(Get-ExecutionPolicy).ToString()
    linguagem=$ExecutionContext.SessionState.LanguageMode.ToString()
    commonApplicationData=$common
    commonNaoVazio=($common.ok -and [bool]$common.valor)
    commonIgualAoPai=($common.ok -and $common.valor -eq $RaizEsperada)
    temp=$env:TEMP; tmp=$env:TMP; scriptRoot=$PSScriptRoot
    tempIgualAoScriptRoot=(Medir { $env:TEMP -eq $PSScriptRoot })
    tmpIgualAoScriptRoot=(Medir { $env:TMP -eq $PSScriptRoot })
    fonte=$fonte
    addType=$(if ($fonte.ok) { Medir { Add-Type -TypeDefinition $script:nativo; $true } })
}
$suite | ConvertTo-Json -Depth 5 -Compress
if (!$suite.addType.ok) { exit 2 }
'@
$file = [IO.File]::Open($arquivo,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write)
try { $bytes = [Text.Encoding]::ASCII.GetBytes($script); $file.Write($bytes,0,$bytes.Length) } finally { $file.Dispose() }
try {
    $hostPs = Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe'
    $politica = (Get-ExecutionPolicy).ToString()
    foreach ($modo in 'minimo','somenteProgramData','somenteAllUsersProfile') {
        $info = [Diagnostics.ProcessStartInfo]::new($hostPs)
        $info.UseShellExecute = $false
        $info.RedirectStandardOutput = $true
        $info.RedirectStandardError = $true
        $info.EnvironmentVariables.Clear()
        $info.EnvironmentVariables['SystemRoot'] = Split-Path ([Environment]::SystemDirectory)
        $info.EnvironmentVariables['TEMP'] = $Temporario
        $info.EnvironmentVariables['TMP'] = $Temporario
        if ($modo -eq 'somenteProgramData') { $info.EnvironmentVariables['ProgramData'] = $raizDados }
        if ($modo -eq 'somenteAllUsersProfile') { $info.EnvironmentVariables['ALLUSERSPROFILE'] = $raizDados }
        $info.Arguments = '-NoProfile -NonInteractive -ExecutionPolicy {0} -File "{1}" -Codigo "{2}" -RaizEsperada "{3}"' -f $politica,$arquivo,$Codigo,$raizDados
        $proc = [Diagnostics.Process]::Start($info)
        try {
            $out = $proc.StandardOutput.ReadToEndAsync()
            $err = $proc.StandardError.ReadToEndAsync()
            if (!$proc.WaitForExit(15000)) { $proc.Kill(); $null = $proc.WaitForExit(5000); throw 'Tempo limite da sonda.' }
            $dados = if ($out.Result.Trim()) { $out.Result | ConvertFrom-Json }
            [pscustomobject]@{ modo=$modo; saida=$proc.ExitCode; erroPolitica=($err.Result -match 'PSSecurityException'); diagnostico=$dados }
            if ($VerificarLocal -and ($proc.ExitCode -ne 0 -or !$dados.commonApplicationData.ok -or
                !$dados.tempIgualAoScriptRoot.valor -or !$dados.tmpIgualAoScriptRoot.valor -or !$dados.addType.ok -or
                ($modo -eq 'minimo' -and $dados.commonNaoVazio))) {
                throw 'Resultado local diferente do ambiente minimo reproduzido.'
            }
        } finally { $proc.Dispose() }
    }
} finally { Remove-Item -LiteralPath $arquivo }
