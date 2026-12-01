function Get-InstanciaIpcEtapa14([uint32]$Id, [string]$CriadoUtc) {
    try {
        $esperado = [datetimeoffset]::Parse($CriadoUtc).UtcDateTime
        $alvo = Get-CimInstance Win32_Process -Filter "ProcessId=$Id" -ErrorAction Stop
        $estado = if (!$alvo) { 'AusenciaConfirmada' }
            elseif ([Math]::Abs(($alvo.CreationDate.ToUniversalTime() - $esperado).Ticks) -ge 10) { 'PidReutilizado' }
            else { 'Presente' }
        [pscustomobject]@{ Estado=$estado; Processo=$alvo }
    } catch {
        $erro = $_.Exception
        $estado = if ($erro -is [UnauthorizedAccessException] -or $erro.HResult -eq -2147024891 -or
            ($erro -is [Microsoft.Management.Infrastructure.CimException] -and $erro.StatusCode.ToString() -eq 'AccessDenied')) {
            'AcessoNegado'
        } else { 'FalhaConsulta' }
        [pscustomobject]@{ Estado=$estado; Processo=$null }
    }
}

function Get-DonoPortaIpcEtapa14([int]$Porta) {
    if (!('MagikaPortaIpcEtapa14' -as [type])) {
        Add-Type -TypeDefinition @'
using System;
using System.ComponentModel;
using System.Runtime.InteropServices;
public static class MagikaPortaIpcEtapa14 {
    [DllImport("iphlpapi.dll")]
    static extern uint GetExtendedTcpTable(IntPtr buffer, ref int size, bool order, int family, int kind, int reserved);
    public static int[] Loopback(int port) {
        var owners = new System.Collections.Generic.List<int>();
        int size = 0;
        uint status = GetExtendedTcpTable(IntPtr.Zero, ref size, false, 2, 3, 0);
        for (int attempt = 0; status == 122 && attempt < 4 && size >= 4 && size <= 16777216; attempt++) {
            int capacity = size;
            IntPtr buffer = Marshal.AllocHGlobal(capacity);
            try {
                status = GetExtendedTcpTable(buffer, ref size, false, 2, 3, 0);
                if (status != 0) continue;
                int count = Marshal.ReadInt32(buffer);
                if (count < 0 || count > (capacity - 4) / 24) throw new InvalidOperationException("Invalid TCP table");
                for (int i = 0; i < count; i++) {
                    int row = 4 + i * 24;
                    int wire = Marshal.ReadInt32(buffer, row + 8);
                    int localPort = ((wire & 255) << 8) | ((wire >> 8) & 255);
                    if (localPort == port && Marshal.ReadInt32(buffer, row + 4) == 0x0100007f)
                        owners.Add(Marshal.ReadInt32(buffer, row + 20));
                }
                return owners.ToArray();
            } finally { Marshal.FreeHGlobal(buffer); }
        }
        throw new Win32Exception((int)status);
    }
}
'@
    }
    $donos = @([MagikaPortaIpcEtapa14]::Loopback($Porta))
    if ($donos.Count -eq 1) { $donos[0] }
}

function Invoke-PerdaSupervisorIpcEtapa14($Pronto, [uint32]$SupervisorEsperado) {
    $sid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    if ($Pronto.evento -ne 'pronto' -or $Pronto.cenario -ne 'supervisor' -or $Pronto.sid -ne $sid -or
        $Pronto.supervisorPID -ne $SupervisorEsperado) { throw 'Manifesto de perda incompativel.' }
    $processos = @{}
    $observacao = [ordered]@{}
    $esperas = [ordered]@{}
    $portaLiberada = $false
    $etapa = 'identidade'
    try {
        foreach ($papel in 'supervisor','destinatario','descendente') {
            $idAlvo = [uint32]$Pronto.("${papel}PID")
            $hora = $Pronto.("${papel}CriadoUtc")
            $instancia = Get-InstanciaIpcEtapa14 $idAlvo $hora
            $observacao[$papel] = $instancia.Estado
            if ($instancia.Estado -ne 'Presente') { throw "${papel}: $($instancia.Estado)." }
            $paiEsperado = switch ($papel) { 'destinatario' { $Pronto.supervisorPID } 'descendente' { $Pronto.destinatarioPID } }
            if ($paiEsperado -and $instancia.Processo.ParentProcessId -ne $paiEsperado) { throw 'Pai divergente.' }
            $dono = Invoke-CimMethod -InputObject $instancia.Processo -MethodName GetOwnerSid -ErrorAction Stop
            if ($dono.ReturnValue -ne 0 -or $dono.Sid -ne $sid) { throw "${papel}: SID indisponivel." }
            $processo = [Diagnostics.Process]::GetProcessById($idAlvo)
            $processos[$papel] = $processo
            # Keep a verified handle open across supervisor termination.
            $null = $processo.Handle
            if ($processo.StartTime.ToUniversalTime() -ne [datetimeoffset]::Parse($hora).UtcDateTime) {
                throw "${papel}: PidReutilizado."
            }
        }
        $etapa = 'listener'
        if ((Get-DonoPortaIpcEtapa14 ([int]$Pronto.porta)) -ne $Pronto.destinatarioPID) {
            throw 'Listener nao vinculado ao destinatario.'
        }
        $etapa = 'espera'
        $processos.supervisor.Kill()
        foreach ($papel in 'supervisor','destinatario','descendente') {
            $esperas[$papel] = if ($processos[$papel].WaitForExit(5000)) { 'SaidaConfirmadaPorHandle' } else { 'AindaAtivo' }
        }
        $tcp = [Net.Sockets.TcpClient]::new()
        try { $tcp.Connect([Net.IPAddress]::Loopback,[int]$Pronto.porta) }
        catch [Net.Sockets.SocketException] {
            if ($_.Exception.SocketErrorCode -ne [Net.Sockets.SocketError]::ConnectionRefused) { throw }
            $portaLiberada = $true
        } finally { $tcp.Dispose() }
        [pscustomobject]@{ ensaio=$Pronto.ensaio; sid=$sid; evento='perdaDoSupervisor'; utc=[datetime]::UtcNow.ToString('o')
            observacao=$observacao; espera=$esperas; portaLiberada=$portaLiberada
            verificacaoCompleta=($portaLiberada -and @($esperas.Values | Where-Object { $_ -ne 'SaidaConfirmadaPorHandle' }).Count -eq 0) }
    } catch {
        [pscustomobject]@{ ensaio=$Pronto.ensaio; sid=$sid; evento='perdaDoSupervisor'; utc=[datetime]::UtcNow.ToString('o')
            etapa=$etapa; observacao=$observacao; espera=$esperas; portaLiberada=$portaLiberada
            verificacaoCompleta=$false; classificacao='Inconclusivo' }
    } finally {
        foreach ($processo in $processos.Values) { $processo.Dispose() }
    }
}
function Wait-RegistroSupervisorIpcEtapa14($Execucao, [int]$PrazoSegundos = 15) {
    $relogio = [Diagnostics.Stopwatch]::StartNew()
    do {
        $linha = Get-Content -LiteralPath $Execucao.Registro -TotalCount 1 -ErrorAction SilentlyContinue
        if ($linha) { return $linha }
        $codigo = $Execucao.Controle.ExitCode()
        if ($null -ne $codigo) {
            # A process may write the record between the previous read and its exit.
            $linha = Get-Content -LiteralPath $Execucao.Registro -TotalCount 1 -ErrorAction SilentlyContinue
            if ($linha) { return $linha }
            break
        }
        Start-Sleep -Milliseconds 100
    } until ($relogio.Elapsed.TotalSeconds -ge $PrazoSegundos)
    $estado = if ($null -eq $codigo) { 'PrazoSemRegistro' } else { 'SaidaSemRegistro' }
    if ($null -eq $codigo) { $codigo = $Execucao.Controle.Stop() }
    $fase = switch ($codigo) {
        20 { 'Identidade' } 21 { 'FonteNativa' } 22 { 'AddType' }
        23 { 'Caminhos' } 24 { 'EntradaIpc' } 25 { 'TempPrivado' }
        26 { 'EncerradoPeloCoordenador' }
        default { 'HostOuErroSemInstrumentacao' }
    }
    throw ([pscustomobject]@{ evento='bootstrap'; ensaio=$Execucao.Ensaio; sid=$Execucao.SID
        pid=$Execucao.SupervisorPID; criadoUtc=$Execucao.SupervisorCriadoUtc; estado=$estado
        saida=$codigo; fase=$fase; politicaSolicitada=$Execucao.PoliticaSolicitada } | ConvertTo-Json -Compress)
}

function Get-ArgumentosSupervisorIpcEtapa14([string]$Script, [string]$Argumentos) {
    $politica = (Get-ExecutionPolicy).ToString()
    "-NoProfile -NonInteractive -ExecutionPolicy $politica -File `"$Script`" $Argumentos"
}

function Get-TemporarioIpcEtapa14([string]$RaizDados, [ValidateSet('autoridade','executor')][string]$Perfil) {
    if ($RaizDados -notmatch '^[A-Za-z]:\\' -or $RaizDados.Substring(2) -match '[:"]') {
        throw 'Raiz CommonApplicationData ausente ou invalida.'
    }
    $raiz = [IO.Path]::GetFullPath($RaizDados)
    Join-Path $raiz "Magika\IntegracaoEtapa14\$Perfil\temp"
}
