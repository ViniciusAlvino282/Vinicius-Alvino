param(
    [Parameter(Mandatory=$true)][ValidatePattern('^[0-9a-f]{32}$')][string]$Ensaio,
    [ValidateRange(49152,65535)][int]$Porta = 51428
)
$ErrorActionPreference = 'Stop'
$identidade = [Security.Principal.WindowsIdentity]::GetCurrent()
$perfil = $identidade.Name.Split('\')[-1]
$servidor = $perfil -eq 'magika_autoridade14'
if (!$servidor -and $perfil -ne 'magika_executor14') { throw 'Use uma conta dedicada.' }
$nomePar = if ($servidor) { 'magika_executor14' } else { 'magika_autoridade14' }
$sidPar = [Security.Principal.NTAccount]::new([Environment]::MachineName,$nomePar).
    Translate([Security.Principal.SecurityIdentifier]).Value
if (!('MagikaThreadsV1' -as [type])) { Add-Type -Path (Join-Path $PSScriptRoot 'threads-etapa14.cs') }

function Observar($alvo,[bool]$proprio) {
    $processo = Get-CimInstance Win32_Process -Filter "ProcessId=$([uint32]$alvo.PID)"
    if (!$processo -or $processo.Name -ne 'node.exe' -or
        $processo.CreationDate.ToUniversalTime().ToString('o') -cne $alvo.CriadoUtc) {
        throw 'Identidade temporal do alvo invalida.'
    }
    $sid = $null
    if ($proprio) {
        $token = Invoke-CimMethod -InputObject $processo -MethodName GetOwnerSid
        if ($token.ReturnValue -ne 0 -or $token.Sid -ne $identidade.User.Value) { throw 'Token proprio divergente.' }
        $sid = $token.Sid
    }
    $threads = @([MagikaThreadsV1]::Enumerar($alvo.PID) | Sort-Object TID)
    $cim = @()
    $erroCim = $null
    try {
        $cim = @(Get-CimInstance Win32_Thread -Filter "ProcessHandle='$([uint32]$alvo.PID)'" |
            ForEach-Object { [uint32]$_.Handle } | Sort-Object)
    } catch { $erroCim = $_.Exception.Message }
    [pscustomobject]@{ PID=$alvo.PID; CriadoUtc=$alvo.CriadoUtc; Pai=$processo.ParentProcessId
        SID=$sid; UTC=[DateTime]::UtcNow.ToString('o'); Threads=$threads; CIM=$cim; ErroCIM=$erroCim }
}

$listener = $null
$cliente = $null
try {
    if ($servidor) {
        $listener = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback,$Porta)
        $listener.ExclusiveAddressUse = $true
        $listener.Start(1)
    }
    $lancador = Join-Path $PSScriptRoot 'iniciar-node-protegido-etapa14.ps1'
    $manifesto = & $lancador -ComFilhoInerte -ThreadsEstaveis -DuracaoSegundos 180 | ConvertFrom-Json
    $relogio = [Diagnostics.Stopwatch]::StartNew()
    if ($servidor) {
        while (!$listener.Pending() -and $relogio.Elapsed.TotalSeconds -lt 60) { Start-Sleep -Milliseconds 100 }
        if (!$listener.Pending()) { throw 'A outra identidade nao chegou a barreira.' }
        $cliente = $listener.AcceptTcpClient()
    } else {
        while (!$cliente -and $relogio.Elapsed.TotalSeconds -lt 60) {
            $tentativa = [Net.Sockets.TcpClient]::new()
            try {
                $tentativa.Connect([Net.IPAddress]::Loopback,$Porta)
                $cliente = $tentativa
            } catch [Net.Sockets.SocketException] {
                $tentativa.Dispose()
                Start-Sleep -Milliseconds 250
            }
        }
        if (!$cliente) { throw 'Barreira indisponivel.' }
    }
    $stream = $cliente.GetStream()
    $stream.ReadTimeout = 60000
    $stream.WriteTimeout = 60000
    $leitor = [IO.StreamReader]::new($stream)
    $escritor = [IO.StreamWriter]::new($stream)
    $escritor.AutoFlush = $true
    function Trocar([string]$fase,$dados) {
        $escritor.WriteLine((@{ Ensaio=$Ensaio; Fase=$fase; Dados=$dados } | ConvertTo-Json -Compress -Depth 5))
        $linha = $leitor.ReadLine()
        if (!$linha -or $linha.Length -gt 4096) { throw 'Mensagem de barreira invalida.' }
        $resposta = $linha | ConvertFrom-Json
        if ($resposta.Ensaio -cne $Ensaio -or $resposta.Fase -cne $fase) { throw 'Fase ou ensaio divergente.' }
        $resposta.Dados
    }
    $par = Trocar 'manifesto' $manifesto
    if ($par.SID -ne $sidPar -or !$par.Filho -or $par.PID -eq $manifesto.PID) { throw 'Manifesto do par invalido.' }
    $alvos = @($manifesto,$manifesto.Filho,$par,$par.Filho)
    $antes = @(for ($i=0; $i -lt $alvos.Count; $i++) { Observar $alvos[$i] ($i -lt 2) })
    if ((Trocar 'pronto' $true) -ne $true) { throw 'Barreira inicial incompleta.' }
    $inicio = [DateTime]::UtcNow.ToString('o')
    $direitos = [ordered]@{
        THREAD_TERMINATE=1; THREAD_SUSPEND_RESUME=2; THREAD_GET_CONTEXT=8; THREAD_SET_CONTEXT=16
        THREAD_SET_INFORMATION=32; THREAD_SET_THREAD_TOKEN=128; WRITE_DAC=0x40000; WRITE_OWNER=0x80000
    }
    $resultados = @(foreach ($processo in $antes) {
        foreach ($thread in $processo.Threads) {
            foreach ($direito in $direitos.GetEnumerator()) {
                [pscustomobject]@{ PID=$processo.PID; TID=$thread.TID; Criacao=$thread.Criacao
                    Direito=$direito.Key; Win32=[MagikaThreadsV1]::Sondar($thread.TID,$direito.Value) }
            }
        }
    })
    $fim = [DateTime]::UtcNow.ToString('o')
    if ((Trocar 'sondado' $true) -ne $true) { throw 'Barreira de sondagem incompleta.' }
    $depois = @(for ($i=0; $i -lt $alvos.Count; $i++) { Observar $alvos[$i] ($i -lt 2) })
    if ((Trocar 'concluido' $true) -ne $true) { throw 'Barreira final incompleta.' }
    $json = [pscustomobject]@{ Ensaio=$Ensaio; Observador=$identidade.User.Value; Manifesto=$manifesto
        Inicio=$inicio; Fim=$fim; Antes=$antes; Depois=$depois; Resultados=$resultados } |
        ConvertTo-Json -Depth 7 -Compress
    $privado = if ($servidor) { 'autoridade' } else { 'executor' }
    $arquivo = "C:\ProgramData\Magika\IntegracaoEtapa14\$privado\temp\threads-$Ensaio.json"
    $saida = [IO.File]::Open($arquivo,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write)
    try {
        $bytes = [Text.Encoding]::UTF8.GetBytes($json)
        $saida.Write($bytes,0,$bytes.Length)
    } finally { $saida.Dispose() }
    Write-Output $arquivo
} finally {
    if ($cliente) { $cliente.Dispose() }
    if ($listener) { $listener.Stop() }
}
