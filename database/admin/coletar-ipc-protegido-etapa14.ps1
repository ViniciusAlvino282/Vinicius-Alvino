[CmdletBinding()]
param(
    [Parameter(Mandatory=$true)][string]$ManifestoProprio,
    [Parameter(Mandatory=$true)][string]$ManifestoPar
)
$ErrorActionPreference = 'Stop'
$identidade = [Security.Principal.WindowsIdentity]::GetCurrent()
$par = switch ($identidade.Name.Split('\')[-1]) {
    'magika_autoridade14' { 'magika_executor14' }
    'magika_executor14' { 'magika_autoridade14' }
    default { throw 'Use uma identidade dedicada.' }
}
if ($identidade.Groups | Where-Object Value -eq 'S-1-5-32-544') { throw 'Conta administrativa.' }
$sidPar = [Security.Principal.NTAccount]::new([Environment]::MachineName,$par).
    Translate([Security.Principal.SecurityIdentifier]).Value
$proprio = $ManifestoProprio | ConvertFrom-Json
$outro = $ManifestoPar | ConvertFrom-Json
if ($proprio.ensaio -ne $outro.ensaio -or $proprio.ensaio -notmatch '^[0-9a-f]{32}$' -or
    $proprio.sid -ne $identidade.User.Value -or $outro.sid -ne $sidPar) { throw 'Manifestos incompativeis.' }

. (Join-Path $PSScriptRoot 'observar-processo-ipc-etapa14.ps1')

$inicio = [datetime]::UtcNow
$medicoes = foreach ($manifesto in $proprio,$outro) {
    if ($manifesto.evento -ne 'pronto' -or $manifesto.cenario -ne 'bilateral') { throw 'Manifesto fora da janela bilateral.' }
    foreach ($papel in 'supervisor','destinatario','descendente') {
        $inicioMedicao = [datetime]::UtcNow.ToString('o')
        $idAlvo = [uint32]$manifesto.("${papel}PID")
        if (!$idAlvo) { throw 'PID ausente.' }
        $criado = [string]$manifesto.("${papel}CriadoUtc")
        $antes = Get-InstanciaIpcEtapa14 $idAlvo $criado
        $processo = $antes.Processo
        $nomeEsperado = if ($papel -eq 'supervisor') { 'powershell.exe' } else { 'node.exe' }
        $correlacionado = $antes.Estado -eq 'Presente' -and $processo.Name -eq $nomeEsperado
        $sidProprioConfirmado = $false
        if ($correlacionado -and $manifesto.sid -eq $proprio.sid) {
            try {
                $dono = Invoke-CimMethod -InputObject $processo -MethodName GetOwnerSid
                $sidProprioConfirmado = $dono.ReturnValue -eq 0 -and $dono.Sid -eq $proprio.sid
            } catch { $sidProprioConfirmado = $false }
            $correlacionado = $sidProprioConfirmado
        }
        if ($correlacionado -and $papel -eq 'destinatario') {
            $correlacionado = $processo.ParentProcessId -eq $manifesto.supervisorPID
        }
        if ($correlacionado -and $papel -eq 'descendente') {
            $correlacionado = $processo.ParentProcessId -eq $manifesto.destinatarioPID
        }
        $aberturas = @()
        $http = @()
        $portaHttp = $null
        $rotaHttp = $null
        $donoPortaInicial = $donoPortaFinal = $null
        $depois = $null
        if ($correlacionado) {
            try {
                $aberturas = @(& (Join-Path $PSScriptRoot 'diagnosticar-processos-etapa14.ps1') -Alvos $idAlvo 3>$null |
                    ForEach-Object { $_ | ConvertFrom-Json } | Where-Object Tipo -eq 'Handle' |
                    Select-Object Direito,Win32)
            } catch { $aberturas = @() }
            if ($papel -eq 'destinatario' -and $manifesto.sid -eq $sidPar) {
                $portaHttp = [int]$manifesto.porta
                $rotaHttp = [string]$manifesto.rotaSonda
                try {
                    $donoPortaInicial = Get-DonoPortaIpcEtapa14 $portaHttp
                    if ($donoPortaInicial -eq $idAlvo) {
                        $saida = & 'C:\Program Files\nodejs\node.exe' (Join-Path $PSScriptRoot 'ensaiar-ipc-etapa14.mjs') sondar $portaHttp $rotaHttp 2>$null
                        if ($saida) { $http = @(($saida | ConvertFrom-Json).negativas) }
                    }
                    $donoPortaFinal = Get-DonoPortaIpcEtapa14 $portaHttp
                } catch { $donoPortaFinal = $null }
            }
            $depois = Get-InstanciaIpcEtapa14 $idAlvo $criado
            $correlacionado = $depois.Estado -eq 'Presente' -and
                $depois.Processo.Name -eq $nomeEsperado -and $depois.Processo.ParentProcessId -eq $processo.ParentProcessId
        }
        [pscustomobject]@{ papel=$papel; pid=$idAlvo; criadoUtc=$criado; paiPID=$processo.ParentProcessId
            paiFinalPID=$depois.Processo.ParentProcessId; estadoInicial=$antes.Estado; estadoFinal=$depois.Estado
            inicioUtc=$inicioMedicao; fimUtc=[datetime]::UtcNow.ToString('o'); portaHttp=$portaHttp
            rotaHttp=$rotaHttp; donoPortaInicial=$donoPortaInicial; donoPortaFinal=$donoPortaFinal; http=$http
            sidAlvo=$manifesto.sid; sidProprioConfirmado=$sidProprioConfirmado
            instavel=!$correlacionado; direitos=$aberturas }
    }
}
[pscustomobject]@{ ensaio=$proprio.ensaio; sid=$identidade.User.Value; sidPar=$sidPar
    inicioUtc=$inicio.ToString('o'); fimUtc=[datetime]::UtcNow.ToString('o')
    medicoes=@($medicoes) } | ConvertTo-Json -Compress -Depth 6
