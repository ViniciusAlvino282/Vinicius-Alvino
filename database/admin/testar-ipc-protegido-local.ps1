[CmdletBinding()]
param(
    [ValidateSet('lancador','supervisor')][string]$Modo = 'lancador',
    [string]$Registro,
    [string]$Ensaio,
    [string]$Cenario
)
$ErrorActionPreference = 'Stop'
$source = [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'iniciar-node-protegido-etapa14.ps1'))
$embedded = [regex]::Match($source, "(?ms)^\x24fonte = @'\r?\n(.*?)\r?\n'@")
if (!$embedded.Success) { throw 'Launcher C# indisponivel.' }
Add-Type -TypeDefinition ($embedded.Groups[1].Value + [Environment]::NewLine +
    [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'ipc-protegido-etapa14.cs')))
$tipo = [MagikaNodeProtegido_TIPO]
$sid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
$systemRoot = Split-Path ([Environment]::SystemDirectory)
$node = 'C:\Program Files\nodejs\node.exe'
if ($Modo -eq 'supervisor') {
    if ($Cenario -eq 'falha') { $node = Join-Path (Split-Path $node) ([guid]::NewGuid().ToString() + '.exe') }
    $tipo::RunIpc($node, $sid, $systemRoot, (Join-Path $PSScriptRoot 'ensaiar-ipc-etapa14.mjs'),
        $Registro, $Ensaio, $Cenario)
    return
}

. (Join-Path $PSScriptRoot 'observar-processo-ipc-etapa14.ps1')
$ps = Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe'

$ensaioBootstrap = [guid]::NewGuid().ToString('N')
$registroBootstrap = Join-Path ([IO.Path]::GetTempPath()) "magika-ipc-local-$ensaioBootstrap.jsonl"
$argsBootstrap = "-NoProfile -NonInteractive -ExecutionPolicy Restricted -File `"$PSCommandPath`" -Modo supervisor -Registro `"$registroBootstrap`" -Ensaio $ensaioBootstrap -Cenario normal"
$inicio = $tipo::StartTracked($node,$sid,$systemRoot,5,$false,$false,$ps,$argsBootstrap,(Split-Path -Parent $registroBootstrap))
try {
    $execucao = [pscustomobject]@{ Ensaio=$ensaioBootstrap; SID=$sid; SupervisorPID=$inicio.Pid
        SupervisorCriadoUtc=$inicio.CreatedUtc; Registro=$registroBootstrap; PoliticaSolicitada='Restricted'; Controle=$inicio }
    $diagnostico = $null
    try { $null = Wait-RegistroSupervisorIpcEtapa14 $execucao }
    catch { $diagnostico = $_.Exception.Message | ConvertFrom-Json }
    if ($diagnostico.estado -ne 'SaidaSemRegistro' -or $diagnostico.saida -ne 1 -or
        $diagnostico.pid -ne $inicio.Pid -or $diagnostico.criadoUtc -ne $inicio.CreatedUtc -or
        [IO.File]::Exists($registroBootstrap)) { throw 'Bloqueio anterior ao script nao demonstrado.' }
    [pscustomobject]@{ cenario='bootstrapRestricted'; resultado='Verificado localmente'; saida=$diagnostico.saida }
} finally {
    $null = $inicio.Stop()
    $inicio.Dispose()
    if (Test-Path -LiteralPath $registroBootstrap) { Remove-Item -LiteralPath $registroBootstrap }
}

foreach ($cenario in 'normal','abrupto','timeout','falha','supervisor','coordenadorAposPronto') {
    $ensaio = [guid]::NewGuid().ToString('N')
    $registro = Join-Path ([IO.Path]::GetTempPath()) "magika-ipc-local-$ensaio.jsonl"
    $cenarioNativo = if ($cenario -eq 'coordenadorAposPronto') { 'supervisor' } else { $cenario }
    $argsSupervisor = Get-ArgumentosSupervisorIpcEtapa14 $PSCommandPath "-Modo supervisor -Registro `"$registro`" -Ensaio $ensaio -Cenario $cenarioNativo"
    $controle = $tipo::StartTracked($node,$sid,$systemRoot,5,$false,$false,$ps,$argsSupervisor,(Split-Path -Parent $registro))
    try {
        $limite = [Diagnostics.Stopwatch]::StartNew()
        do {
            $linhas = if (Test-Path -LiteralPath $registro) {
                @(Get-Content -LiteralPath $registro | ForEach-Object { $_ | ConvertFrom-Json })
            }
            $pronto = $linhas | Where-Object evento -eq 'pronto'
            if ($cenario -eq 'supervisor' -and $pronto) {
                $perda = Invoke-PerdaSupervisorIpcEtapa14 $pronto $controle.Pid
                if (!$perda.verificacaoCompleta) { throw 'Perda do supervisor inconclusiva.' }
                break
            }
            if ($cenario -eq 'coordenadorAposPronto' -and $pronto) {
                $alvos = @()
                try {
                    foreach ($papel in 'destinatario','descendente') {
                        $alvo = [Diagnostics.Process]::GetProcessById($pronto.("${papel}PID"))
                        $alvos += $alvo
                        $null = $alvo.Handle
                        if ($alvo.StartTime.ToUniversalTime() -ne [datetimeoffset]::Parse($pronto.("${papel}CriadoUtc")).UtcDateTime) {
                            throw 'Identidade de processo divergente.'
                        }
                    }
                    try { throw 'FalhaLocalAposPronto' }
                    catch { if ($_.Exception.Message -ne 'FalhaLocalAposPronto') { throw } }
                    finally { $saida = $controle.Stop() }
                    if ($saida -ne 26 -or !$controle.Wait(0) -or $pronto.supervisorPID -ne $controle.Pid) {
                        throw 'Saida apos falha do coordenador nao comprovada.'
                    }
                    foreach ($alvo in $alvos) {
                        if (!$alvo.WaitForExit(5000)) { throw 'Processo do job ainda ativo.' }
                    }
                } finally { foreach ($alvo in $alvos) { $alvo.Dispose() } }
                break
            }
            if ($linhas | Where-Object evento -in 'limpo','falha') { break }
            Start-Sleep -Milliseconds 100
        } until ($controle.Wait(0) -or $limite.ElapsedMilliseconds -ge 20000)
        if (!$controle.Wait(5000)) { throw 'Supervisor ainda ativo.' }
        if (Test-Path -LiteralPath $registro) {
            $linhas = @(Get-Content -LiteralPath $registro | ForEach-Object { $_ | ConvertFrom-Json })
        }
        $fim = $linhas | Select-Object -Last 1
        $esperado = if ($cenarioNativo -eq 'supervisor') { 'pronto' } else { 'limpo' }
        if ($fim.evento -ne $esperado -or $fim.ensaio -ne $ensaio -or $fim.sid -ne $sid) {
            throw "Cenario ${cenario}: $($linhas | ConvertTo-Json -Compress -Depth 5)"
        }
        if ($cenarioNativo -ne 'supervisor' -and !$fim.recursosFechados) { throw 'Fechamento de recursos nao demonstrado.' }
        if ($cenario -in 'normal','abrupto' -and (!$fim.portaLiberada -or !$fim.descendenteEncerrado -or !$fim.destinatarioEncerrado)) {
            throw 'Limpeza incompleta.'
        }
        if ($cenario -eq 'timeout' -and (!$fim.timeout -or !$fim.destinatarioEncerrado -or !$fim.semProntidao -or
            !$fim.jobFechado -or $fim.saida -ne 1)) { throw 'Timeout e limpeza nao demonstrados.' }
        if ($cenario -eq 'falha' -and ($fim.win32 -ne 2 -or $fim.destinatarioCriado -ne $false -or !$fim.jobFechado)) {
            throw 'Falha de criacao e limpeza nao demonstradas.'
        }
        [pscustomobject]@{ cenario=$cenario; resultado='Verificado localmente' }
    } finally {
        try { $null = $controle.Stop() } finally { $controle.Dispose() }
        if (Test-Path -LiteralPath $registro) { Remove-Item -LiteralPath $registro }
    }
}
