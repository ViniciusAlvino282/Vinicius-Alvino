[CmdletBinding()]
param(
    [Parameter(Mandatory=$true)][string]$ManifestoJson
)

$ErrorActionPreference = 'Stop'
$manifesto = $ManifestoJson | ConvertFrom-Json
$id = [Security.Principal.WindowsIdentity]::GetCurrent()
$perfil = $id.Name.Split('\')[-1]
$par = switch ($perfil) {
    'magika_autoridade14' { 'magika_executor14' }
    'magika_executor14' { 'magika_autoridade14' }
    default { throw 'Execute em uma identidade dedicada.' }
}
$proprio = $manifesto.SID -eq $id.User.Value
$conta = if ($proprio) { $perfil } else { $par }
$sidEsperado = [Security.Principal.NTAccount]::new([Environment]::MachineName, $conta).
    Translate([Security.Principal.SecurityIdentifier]).Value
if ($manifesto.SID -ne $sidEsperado -or !$manifesto.Filho -or $manifesto.HerancaMarcador -ne 'Ausente') {
    throw 'Manifesto incompatível com o ensaio protegido.'
}

$sonda = Join-Path $PSScriptRoot 'diagnosticar-processos-etapa14.ps1'
$esperado = if ($proprio) { 0 } else { 5 }
foreach ($alvo in @($manifesto, $manifesto.Filho)) {
    $registros = @()
    $falha = $null
    try {
        $argsSonda = @{ Alvos = [uint32]$alvo.PID; CriadoUtcEsperado = [string]$alvo.CriadoUtc; TodasThreads = $true }
        if ($alvo.TID) { $argsSonda.ThreadInicial = [uint32]$alvo.TID }
        $registros = @(& $sonda @argsSonda | ForEach-Object { $_ | ConvertFrom-Json })
    } catch { $falha = $_.Exception.Message }
    $processo = @($registros | Where-Object Tipo -eq 'Alvo')
    $acessos = @($registros | Where-Object Tipo -in @('Handle', 'Thread'))
    $threads = @($acessos | Where-Object Tipo -eq 'Thread' | Group-Object TID)
    $descritor = @($registros | Where-Object Tipo -eq 'Descritor')
    $descritoresThreads = @($registros | Where-Object Tipo -eq 'DescritorThread')
    $identidadeValida = $processo.Count -eq 1 -and $processo[0].Nome -eq 'node.exe' -and
        (!$processo[0].SIDToken -or $processo[0].SIDToken -eq $sidEsperado)
    if ($alvo -eq $manifesto.Filho) {
        $identidadeValida = $identidadeValida -and $processo[0].Pai -eq $manifesto.PID
    }
    if ($proprio) {
        $identidadeValida = $identidadeValida -and $processo[0].SIDToken -eq $sidEsperado -and
            $descritor.Count -eq 1 -and $descritor[0].Proprietario -eq $sidEsperado
    }
    $foraDoEsperado = @($acessos | Where-Object Win32 -ne $esperado)
    $reprovado = @($foraDoEsperado | Where-Object Win32 -in @(0, 5)).Count -gt 0
    if ($proprio) {
        $sidsPermitidos = @($sidEsperado, 'S-1-5-18')
        foreach ($sd in @($descritor) + @($descritoresThreads)) {
            $sids = @($sd.ACEs -split '; ' | ForEach-Object {
                $campos = $_ -split '\|'
                if ($campos.Count -eq 4 -and $campos[0] -eq 'AccessAllowed') { $campos[1] }
                else { 'ACE inesperada' }
            })
            if ($sd.Proprietario -ne $sidEsperado -or $sids.Count -ne 2 -or
                $sidEsperado -notin $sids -or 'S-1-5-18' -notin $sids -or
                ($sids | Where-Object { $_ -notin $sidsPermitidos })) {
                $reprovado = $true
            }
        }
    }
    $completo = @($acessos | Where-Object Tipo -eq 'Handle').Count -eq 7 -and $threads.Count -gt 0 -and
        !($threads | Where-Object Count -ne 8) -and
        (!$alvo.TID -or @($acessos | Where-Object Inicial -eq $true).Count -eq 8) -and
        (!$proprio -or ($descritoresThreads.Count -eq $threads.Count -and
            !($threads | Where-Object { [uint32]$_.Name -notin $descritoresThreads.TID })))
    $estado = if (!$identidadeValida) { 'Inconclusivo' }
        elseif ($reprovado) { 'Reprovado' }
        elseif ($falha -or !$completo -or $foraDoEsperado.Count) { 'Inconclusivo' }
        elseif (!$proprio -and !$processo[0].SIDToken) { 'Inconclusivo' }
        else { 'Aprovado' }
    [pscustomobject]@{ Estado=$estado; ControleProprio=$proprio; Observador=$id.User.Value
        SIDEsperado=$sidEsperado; PID=$alvo.PID; CriadoUtc=$alvo.CriadoUtc; Falha=$falha
        Registros=$registros } | ConvertTo-Json -Compress -Depth 6
}
