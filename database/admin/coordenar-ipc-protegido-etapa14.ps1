[CmdletBinding()]
param(
    [Parameter(Mandatory=$true)][ValidatePattern('^[0-9a-f]{32}$')][string]$Ensaio,
    [ValidateRange(49152,65535)][int]$Porta = 51429
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'observar-processo-ipc-etapa14.ps1')
$identidade = [Security.Principal.WindowsIdentity]::GetCurrent()
$servidor = $identidade.Name.Split('\')[-1] -eq 'magika_autoridade14'
if (!$servidor -and $identidade.Name.Split('\')[-1] -ne 'magika_executor14') { throw 'Use uma conta dedicada.' }
if ($identidade.Groups | Where-Object Value -eq 'S-1-5-32-544') { throw 'Conta administrativa.' }
$nomePar = if ($servidor) { 'magika_executor14' } else { 'magika_autoridade14' }
$sidPar = [Security.Principal.NTAccount]::new([Environment]::MachineName,$nomePar).
    Translate([Security.Principal.SecurityIdentifier]).Value

# Same loopback rendezvous and Ensaio/Fase/Dados framing as the threads collection.
$listener = $cliente = $exec = $null
$observacao = $arquivo = $null
try {
    $relogio = [Diagnostics.Stopwatch]::StartNew()
    if ($servidor) {
        $listener = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback,$Porta)
        $listener.ExclusiveAddressUse = $true
        $listener.Start(1)
        while (!$listener.Pending() -and $relogio.Elapsed.TotalSeconds -lt 60) { Start-Sleep -Milliseconds 100 }
        if (!$listener.Pending()) { throw 'Par ausente.' }
        $cliente = $listener.AcceptTcpClient()
    } else {
        while (!$cliente -and $relogio.Elapsed.TotalSeconds -lt 60) {
            $tentativa = [Net.Sockets.TcpClient]::new()
            try { $tentativa.Connect([Net.IPAddress]::Loopback,$Porta); $cliente = $tentativa }
            catch [Net.Sockets.SocketException] { $tentativa.Dispose(); Start-Sleep -Milliseconds 250 }
        }
        if (!$cliente) { throw 'Barreira indisponivel.' }
    }
    $stream = $cliente.GetStream()
    $stream.ReadTimeout = 20000
    $stream.WriteTimeout = 20000
    $leitor = [IO.StreamReader]::new($stream)
    $escritor = [IO.StreamWriter]::new($stream)
    $escritor.AutoFlush = $true
    function Trocar([string]$Fase,$Dados) {
        $escritor.WriteLine((@{ Ensaio=$Ensaio; Fase=$Fase; Dados=$Dados } | ConvertTo-Json -Compress -Depth 4))
        $linha = [Text.StringBuilder]::new()
        while ($linha.Length -lt 4096) {
            $caractere = $leitor.Read()
            if ($caractere -eq 10) { break }
            if ($caractere -eq -1) { throw 'Barreira terminou antes do quadro.' }
            $null = $linha.Append([char]$caractere)
        }
        if ($linha.Length -ge 4096) { throw 'Quadro excede o limite.' }
        $resposta = $linha.ToString() | ConvertFrom-Json
        if ($resposta.Ensaio -cne $Ensaio -or $resposta.Fase -cne $Fase) { throw 'Ensaio ou fase divergente.' }
        $resposta.Dados
    }
    if ((Trocar 'iniciar' $identidade.User.Value) -cne $sidPar) { throw 'SID anunciado pelo par divergente.' }
    $exec = & (Join-Path $PSScriptRoot 'iniciar-node-protegido-etapa14.ps1') -EnsaioIpc $Ensaio -CenarioIpc bilateral -AcompanharSupervisor
    $linha = Wait-RegistroSupervisorIpcEtapa14 $exec
    $meu = $linha | ConvertFrom-Json
    if ($meu.evento -ne 'pronto' -or $meu.ensaio -ne $Ensaio -or $meu.sid -ne $identidade.User.Value -or
        $meu.supervisorPID -ne $exec.SupervisorPID -or $meu.supervisorCriadoUtc -cne $exec.SupervisorCriadoUtc) {
        throw "Prontidao invalida. Registro: $($exec.Registro)"
    }
    $campos = @('evento','ensaio','sid','cenario','utc','porta','rotaSonda','supervisorPID','supervisorCriadoUtc',
        'destinatarioPID','destinatarioCriadoUtc','descendentePID','descendenteCriadoUtc')
    $par = Trocar 'manifesto' ($meu | Select-Object -Property $campos)
    if ($par.sid -ne $sidPar -or $par.ensaio -ne $Ensaio -or $par.evento -ne 'pronto' -or
        @($par.PSObject.Properties.Name | Where-Object { $_ -notin $campos }).Count) { throw 'Manifesto do par invalido.' }
    $parametros = @{ ManifestoProprio=$linha; ManifestoPar=($par | ConvertTo-Json -Compress) }
    $obs = & (Join-Path $PSScriptRoot 'coletar-ipc-protegido-etapa14.ps1') @parametros
    $observacao = $obs | ConvertFrom-Json
    $arquivo = Join-Path (Split-Path -Parent $exec.Registro) "ipc-$Ensaio-observacao.json"
    $relogio.Restart()
    do {
        $final = Get-Content -LiteralPath $exec.Registro -Tail 1 | ConvertFrom-Json
        if ($final.evento -eq 'pronto') { Start-Sleep -Milliseconds 250 }
    } until ($final.evento -ne 'pronto' -or $relogio.Elapsed.TotalSeconds -ge 55)
    if ($final.evento -eq 'pronto' -or !$exec.Controle.Wait(5000)) { throw 'Encerramento do supervisor nao confirmado.' }
    if ($final.evento -ne 'limpo' -or $exec.Controle.ExitCode() -ne 0) { throw 'Supervisor terminou sem limpeza validada.' }
    $observacao | Add-Member -NotePropertyName saidaSupervisor -NotePropertyValue ([pscustomobject]@{
        pid=$exec.SupervisorPID; criadoUtc=$exec.SupervisorCriadoUtc; saida=0; observadoUtc=[datetime]::UtcNow.ToString('o')
    })
    [pscustomobject]@{ Ensaio=$Ensaio; Registro=$exec.Registro; Observacao=$arquivo; EventoFinal=$final.evento }
} finally {
    if ($exec -and $exec.Controle) {
        try {
            $codigo = $exec.Controle.ExitCode()
            if ($null -eq $codigo) {
                $codigo = $exec.Controle.Stop()
                Write-Warning ("Supervisor encerrado apos falha da coordenacao. PID={0}; CriadoUtc={1}; Saida={2}" -f
                    $exec.SupervisorPID,$exec.SupervisorCriadoUtc,$codigo)
            }
        } catch {
            Write-Warning ("Saida do supervisor nao confirmada. PID={0}; CriadoUtc={1}" -f $exec.SupervisorPID,$exec.SupervisorCriadoUtc)
        } finally { $exec.Controle.Dispose() }
    }
    if ($cliente) { $cliente.Dispose() }
    if ($listener) { $listener.Stop() }
    if ($null -ne $observacao -and $arquivo) {
        $saida = [IO.File]::Open($arquivo,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write)
        try {
            $bytes = [Text.Encoding]::UTF8.GetBytes(($observacao | ConvertTo-Json -Depth 8 -Compress))
            $saida.Write($bytes,0,$bytes.Length)
            $saida.Flush()
        } finally { $saida.Dispose() }
    }
}
