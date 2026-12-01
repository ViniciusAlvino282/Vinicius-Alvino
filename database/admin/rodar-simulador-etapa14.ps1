[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidateSet('autoridade','executor')][string]$Perfil,
    [Parameter(Mandatory)][guid]$Ensaio,
    [switch]$SomenteIpc
)

$ErrorActionPreference = 'Stop'
$identidade = [Security.Principal.WindowsIdentity]::GetCurrent()
$conta = "$env:COMPUTERNAME\magika_${Perfil}14"
$principal = [Security.Principal.WindowsPrincipal]::new($identidade)
if ($identidade.Name -ine $conta -or
    $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator) -or
    @($identidade.Groups | Where-Object Value -eq 'S-1-5-32-544').Count) {
    throw "Use o console dedicado sem elevacao de $conta."
}
if ($Ensaio -eq [guid]::Empty) { throw 'Informe um ID de ensaio novo.' }

function Read-Segredo([string]$Prompt) {
    $seguro = Read-Host -Prompt $Prompt -AsSecureString
    $buffer = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($seguro)
    try { [Runtime.InteropServices.Marshal]::PtrToStringBSTR($buffer) }
    finally {
        [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($buffer)
        $seguro.Dispose()
    }
}

function New-ConfiguracaoJson([string]$Perfil, [hashtable]$Config) {
    Add-Type -AssemblyName System.Web.Extensions
    $dados = [Collections.Generic.Dictionary[string,object]]::new()
    try {
        # Strip the PowerShell wrapper before handing values to the CLR serializer.
        $dados.Add('execucaoId',[string]$Config.execucaoId.PSObject.BaseObject)
        $dados.Add('token',[string]$Config.token.PSObject.BaseObject)
        $dados.Add('expiraEm',[long]$Config.expiraEm.PSObject.BaseObject)
        if ($Perfil -eq 'autoridade') {
            $dados.Add('banco',[string]$Config.banco.PSObject.BaseObject)
            $dados.Add('usuario',[string]$Config.usuario.PSObject.BaseObject)
            $dados.Add('senha',[string]$Config.senha.PSObject.BaseObject)
        } else {
            $dados.Add('porta',[int]$Config.porta.PSObject.BaseObject)
        }
        $serializador = [Web.Script.Serialization.JavaScriptSerializer]::new()
        $serializador.Serialize($dados)
    } finally {
        $dados.Clear()
    }
}

function Write-EvidenciaHttpExecutor([string]$Texto) {
    $esperadas = @(
        'HTTP 200 com token valido',
        'HTTP 401 sem token',
        'HTTP 401 com token invalido'
    )
    $linhas = @($Texto -split '\r?\n' | Where-Object { $_ -ne '' })
    foreach ($linha in $linhas) {
        if ($linha -cin $esperadas -or $linha -cmatch '^FALHA=[A-Za-z0-9_]+:[A-Za-z0-9_]+$') {
            Write-Host $linha
        }
    }
    return ($linhas.Count -eq $esperadas.Count -and
        ($linhas -join [char]10) -ceq ($esperadas -join [char]10))
}

function Get-DireitosLeituraPipe {
    # CreateFile can add FILE_READ_ATTRIBUTES to the requested mask.
    [IO.Pipes.PipeAccessRights]'ReadData, ReadAttributes, ReadPermissions, Synchronize'
}

function Assert-AclPipe($Canal, $Autoridade, $Executor) {
    $acl = $Canal.GetAccessControl()
    $sidTipo = [Security.Principal.SecurityIdentifier]
    if (!$acl.GetOwner($sidTipo).Equals($Autoridade) -or !$acl.AreAccessRulesProtected -or
        !$acl.AreAccessRulesCanonical) { throw 'Proprietario ou protecao do pipe incorreto.' }
    $regras = @($acl.GetAccessRules($true,$true,$sidTipo))
    $esperadas = @{
        $Autoridade.Value = 'Allow:' + [int][IO.Pipes.PipeAccessRights]::FullControl
        $Executor.Value = 'Allow:' + [int](Get-DireitosLeituraPipe)
        'S-1-5-2' = 'Deny:' + [int][IO.Pipes.PipeAccessRights]::FullControl
    }
    if ($regras.Count -ne $esperadas.Count) { throw 'Quantidade de regras do pipe incorreta.' }
    foreach ($regra in $regras) {
        $valor = [string]$regra.AccessControlType + ':' + [int]$regra.PipeAccessRights
        $sid = $regra.IdentityReference.Value
        if ($regra.IsInherited -or $esperadas[$sid] -cne $valor) { throw 'Regra do pipe divergente.' }
        $esperadas.Remove($sid)
    }
}

function New-CanalEtapa14([string]$Nome, $Autoridade, $Executor) {
    $acl = [IO.Pipes.PipeSecurity]::new()
    $acl.SetOwner($Autoridade)
    $acl.SetAccessRuleProtection($true,$false)
    $acl.AddAccessRule([IO.Pipes.PipeAccessRule]::new([Security.Principal.SecurityIdentifier]::new('S-1-5-2'),
        [IO.Pipes.PipeAccessRights]::FullControl,'Deny'))
    $acl.AddAccessRule([IO.Pipes.PipeAccessRule]::new($Autoridade,[IO.Pipes.PipeAccessRights]::FullControl,'Allow'))
    $acl.AddAccessRule([IO.Pipes.PipeAccessRule]::new($Executor,(Get-DireitosLeituraPipe),'Allow'))
    [IO.Pipes.NamedPipeServerStream]::new($Nome,'Out',1,'Byte','Asynchronous',0,4096,$acl,'None')
}

function Connect-CanalEtapa14([string]$Nome, [int]$Prazo) {
    $canal = [IO.Pipes.NamedPipeClientStream]::new('.',$Nome,(Get-DireitosLeituraPipe),
        'Asynchronous','Identification','None')
    try {
        $canal.Connect($Prazo)
        return $canal
    } catch {
        $canal.Dispose()
        throw
    }
}

function Read-CanalEtapa14($Canal,[byte[]]$Mensagem) {
    $prazo = [Diagnostics.Stopwatch]::StartNew()
    $offset = 0
    while ($offset -lt $Mensagem.Length) {
        $leitura = $Canal.ReadAsync($Mensagem,$offset,$Mensagem.Length-$offset)
        if (!$leitura.Wait([Math]::Max(0,20000-[int]$prazo.ElapsedMilliseconds))) {
            throw [TimeoutException]::new('Espera pelo pacote IPC excedida.')
        }
        if ($leitura.Result -eq 0) { throw [IO.EndOfStreamException]::new('Pacote IPC incompleto.') }
        $offset += $leitura.Result
    }
}

function Write-FalhaEtapa14([string]$Fase,[Exception]$Erro,[string]$Nome) {
    $erroBase = $Erro.GetBaseException()
    $hr = '{0:X8}' -f $erroBase.HResult
    $win32 = if ($erroBase -is [ComponentModel.Win32Exception]) { $erroBase.NativeErrorCode }
        elseif ($hr.StartsWith('8007')) { $erroBase.HResult -band 65535 }
    $classe = switch ($win32) {
        2 { 'pipe_inexistente' }
        3 { 'pipe_inexistente' }
        5 { 'acesso_negado' }
        109 { 'pipe_fechado' }
        121 { 'timeout' }
        231 { 'pipe_ocupado' }
        default { 'falha' }
    }
    if ($erroBase -is [TimeoutException]) {
        $classe = 'timeout'
        if ($Fase -eq 'conectar_pipe') {
            # Connect retries missing names until its deadline. Report visibility at failure time separately.
            try {
                $visivel = [IO.Directory]::GetFiles('\\.\pipe\') -contains ('\\.\pipe\' + $Nome)
                if (!$visivel) { $classe = 'pipe_nao_visivel_no_timeout' }
                Write-Host "IPC_PIPE_VISIVEL_NO_TIMEOUT=$visivel"
            } catch {
                Write-Host 'IPC_PIPE_VISIVEL_NO_TIMEOUT=indeterminado'
            }
        }
    }
    if ($erroBase -is [UnauthorizedAccessException]) { $classe = 'acesso_negado' }
    if ($null -eq $win32) { $win32 = 'indisponivel' }
    Write-Host "IPC_FALHA fase=$Fase classe=$classe tipo=$($erroBase.GetType().Name) hresult=$hr win32=$win32"
}

$sidTipo = [Security.Principal.SecurityIdentifier]
$sidAutoridade = [Security.Principal.NTAccount]::new($env:COMPUTERNAME,'magika_autoridade14').Translate($sidTipo)
$sidExecutor = [Security.Principal.NTAccount]::new($env:COMPUTERNAME,'magika_executor14').Translate($sidTipo)
$sidEsperado = if ($Perfil -eq 'autoridade') { $sidAutoridade } else { $sidExecutor }
if ($sidAutoridade.Equals($sidExecutor) -or !$identidade.User.Equals($sidEsperado)) {
    throw 'SIDs locais divergentes das contas dedicadas.'
}
$nomeCanal = 'magika-etapa14-' + $Ensaio.ToString('N')
Write-Host "IPC_INICIO perfil=$Perfil pipe=$nomeCanal sessao=$([Diagnostics.Process]::GetCurrentProcess().SessionId) sid_local=validado"
# Wire format: 32 bearer bytes, 8 little-endian expiry bytes, 2 little-endian port bytes.
$mensagem = [byte[]]::new(42)
$canal = $null
$processo = $null
$saida = $null
$executorConfirmado = $false
$faseLocal = 'configuracao'
$config = @{ execucaoId = $Ensaio.ToString() }

try {
    if ($SomenteIpc) {
        if ($Perfil -eq 'autoridade') {
            $faseLocal = 'criar_pipe'
            $canal = New-CanalEtapa14 $nomeCanal $sidAutoridade $sidExecutor
            $faseLocal = 'auditar_acl_pipe'
            Assert-AclPipe $canal $sidAutoridade $sidExecutor
            $espera = $canal.WaitForConnectionAsync()
            Write-Host "IPC_PRONTO_TESTE id=$Ensaio acl=validada"
            $faseLocal = 'aguardar_executor'
            if (!$espera.Wait(120000)) { throw [TimeoutException]::new('Executor ausente.') }
            $faseLocal = 'entregar_controle'
            $mensagem[0] = 42
            if (!$canal.WriteAsync($mensagem,0,$mensagem.Length).Wait(5000)) {
                throw [TimeoutException]::new('Escrita do controle IPC excedeu o prazo.')
            }
        } else {
            $faseLocal = 'conectar_pipe'
            $canal = Connect-CanalEtapa14 $nomeCanal 120000
            $faseLocal = 'auditar_acl_pipe'
            Assert-AclPipe $canal $sidAutoridade $sidExecutor
            $faseLocal = 'ler_controle'
            Read-CanalEtapa14 $canal $mensagem
            if ($mensagem[0] -ne 42) { throw 'Controle IPC invalido.' }
        }
        Write-Host "IPC_TESTE_OK perfil=$Perfil"
        return
    }
    if ($Perfil -eq 'autoridade') {
        $config.banco = 'magika_adaptador_b178e92c'
        $config.usuario = Read-Host 'Login PostgreSQL delegado existente'
        if ($config.usuario -cnotmatch '^magika_login_[a-z0-9_]+$') { throw 'Login delegado invalido.' }
        $config.senha = Read-Segredo 'Senha PostgreSQL'
        $faseLocal = 'criar_pipe'
        $canal = New-CanalEtapa14 $nomeCanal $sidAutoridade $sidExecutor
        $faseLocal = 'auditar_acl_pipe'
        Assert-AclPipe $canal $sidAutoridade $sidExecutor
        Write-Host 'IPC_PIPE_CRIADO acl=validada'
        $rng = [Security.Cryptography.RandomNumberGenerator]::Create()
        $bytesBearer = [byte[]]::new(32)
        try {
            $rng.GetBytes($bytesBearer)
            [Array]::Copy($bytesBearer,$mensagem,32)
        } finally {
            [Array]::Clear($bytesBearer,0,$bytesBearer.Length)
            $rng.Dispose()
        }
        $config.expiraEm = [DateTimeOffset]::UtcNow.AddMinutes(5).ToUnixTimeMilliseconds()
        [BitConverter]::GetBytes([long]$config.expiraEm).CopyTo($mensagem,32)
    } else {
        $faseLocal = 'conectar_pipe'
        $canal = Connect-CanalEtapa14 $nomeCanal 120000
        $faseLocal = 'auditar_acl_pipe'
        Assert-AclPipe $canal $sidAutoridade $sidExecutor
        $faseLocal = 'ler_bearer'
        Read-CanalEtapa14 $canal $mensagem
        $canal.Dispose()
        $canal = $null
        $config.expiraEm = [BitConverter]::ToInt64($mensagem,32)
        $config.porta = [int][BitConverter]::ToUInt16($mensagem,40)
        if ($config.porta -eq 0) { throw 'Porta recebida invalida.' }
    }
    $config.token = [BitConverter]::ToString($mensagem,0,32).Replace('-','').ToLowerInvariant()
    if ($Perfil -eq 'executor') { [Array]::Clear($mensagem,0,$mensagem.Length) }

    $node = Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'nodejs\node.exe'
    $script = Join-Path $PSScriptRoot 'rodar-simulador-etapa14.mjs'
    $inicio = [Diagnostics.ProcessStartInfo]::new($node, ('"{0}" {1}' -f $script,$Perfil))
    $inicio.UseShellExecute = $false
    $inicio.CreateNoWindow = $true
    $inicio.RedirectStandardInput = $true
    $inicio.RedirectStandardOutput = $true
    $inicio.RedirectStandardError = $true
    $inicio.EnvironmentVariables.Clear()
    $inicio.EnvironmentVariables['SystemRoot'] = Split-Path ([Environment]::SystemDirectory)
    $faseLocal = 'serializar_json'
    $payload = [Text.Encoding]::UTF8.GetBytes((New-ConfiguracaoJson $Perfil $config))
    try {
        $faseLocal = 'iniciar_node_runner'
        $processo = [Diagnostics.Process]::Start($inicio)
        $stderr = $processo.StandardError.BaseStream.CopyToAsync([IO.Stream]::Null)
        if ($Perfil -eq 'executor') { $saida = $processo.StandardOutput.ReadToEndAsync() }
        $faseLocal = 'enviar_stdin_runner'
        $processo.StandardInput.WriteLine([Convert]::ToBase64String($payload))
        $processo.StandardInput.Flush()
    } finally {
        [Array]::Clear($payload,0,$payload.Length)
        $config.Clear()
    }

    if ($Perfil -eq 'autoridade') {
        $faseLocal = 'prontidao_runner'
        $prazo = [Diagnostics.Stopwatch]::StartNew()
        $portaHttp = 0
        while ($portaHttp -eq 0) {
            $pronto = $processo.StandardOutput.ReadLineAsync()
            if (!$pronto.Wait([Math]::Max(0,20000-[int]$prazo.ElapsedMilliseconds))) {
                Write-Host 'PRONTIDAO=timeout_runner'
                throw 'Prazo de prontidao excedido.'
            }
            if ($null -eq $pronto.Result) {
                Write-Host 'PRONTIDAO=eof_runner'
                throw 'Runner fechou stdout antes de informar a porta.'
            }
            $linhaPronta = [regex]::Match($pronto.Result,'^PORTA=([0-9]{1,5})$')
            if ($linhaPronta.Success) {
                $portaHttp = [uint16]$linhaPronta.Groups[1].Value
                if ($portaHttp -eq 0) { throw 'Porta informada invalida.' }
            } elseif ($pronto.Result -cmatch '^(?:(?:FASE|FASE_SERVIDOR|FALHA|FALHA_SERVIDOR|PRONTIDAO|SAIDA_SERVIDOR)=[A-Za-z0-9_:]+)$') {
                Write-Host $pronto.Result
            } else {
                throw 'Registro inesperado durante a prontidao.'
            }
        }
        [BitConverter]::GetBytes($portaHttp).CopyTo($mensagem,40)
        $saida = $processo.StandardOutput.ReadToEndAsync()
        $conexao = $canal.WaitForConnectionAsync()
        Write-Host "Servidor pronto. Informe ao executor somente o ID publico: $Ensaio"
        $faseLocal = 'aguardar_executor'
        $prazoEntrega = [Diagnostics.Stopwatch]::StartNew()
        while (!$conexao.Wait(200)) {
            if ($processo.HasExited) { throw 'Runner encerrou enquanto aguardava o executor.' }
            if ($prazoEntrega.ElapsedMilliseconds -ge 120000) { throw [TimeoutException]::new('Executor nao se conectou no prazo.') }
        }
        if ($processo.HasExited) { throw 'Runner encerrou antes da entrega.' }
        $faseLocal = 'entregar_bearer'
        if ([BitConverter]::ToInt64($mensagem,32) -le [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()) {
            throw [TimeoutException]::new('Bearer expirado antes da entrega.')
        }
        $envio = $canal.WriteAsync($mensagem,0,$mensagem.Length)
        if (!$envio.Wait(5000)) { throw [TimeoutException]::new('Prazo de entrega do bearer excedido.') }
        $canal.Dispose()
        $canal = $null
        [Array]::Clear($mensagem,0,$mensagem.Length)
        $null = Read-Host 'Apos o resultado no executor, pressione Enter para encerrar'
    }
    $faseLocal = 'encerrar_runner'
    $processo.StandardInput.Close()
    if (!$processo.WaitForExit(30000)) { throw 'Prazo do runner esgotado.' }
    if ($Perfil -eq 'executor') {
        $faseLocal = 'evidencia_http_executor'
        if (!$saida.Wait(2000)) { throw [TimeoutException]::new('Captura HTTP incompleta.') }
        $executorConfirmado = Write-EvidenciaHttpExecutor $saida.Result
        if ($processo.ExitCode -eq 0 -and !$executorConfirmado) {
            throw 'Runner saiu sem confirmar as tres respostas HTTP.'
        }
    }
    if ($processo.ExitCode -ne 0) { throw 'O runner nao concluiu com codigo zero.' }
} catch {
    Write-FalhaEtapa14 $faseLocal $_.Exception $nomeCanal
    throw "Falha na fase local: $faseLocal."
} finally {
    try {
        if ($canal) { $canal.Dispose() }
    } finally {
        [Array]::Clear($mensagem,0,$mensagem.Length)
        $config.Clear()
        if ($processo) {
            try { $processo.StandardInput.Close() } catch {}
            if (!$processo.WaitForExit(20000)) {
                $processo.Kill()
                $null = $processo.WaitForExit(5000)
            }
            if ($Perfil -eq 'autoridade' -and $saida -and $saida.Wait(2000)) {
                foreach ($linha in ($saida.Result -split '\r?\n')) {
                    if ($linha -cmatch '^(?:(?:FASE|FASE_SERVIDOR|FALHA|FALHA_SERVIDOR|PRONTIDAO|SAIDA_SERVIDOR)=[A-Za-z0-9_:]+|Servidor encerrou com codigo 0\. Porta recusou conexao\. Sessoes do servidor: 0\.)$') {
                        Write-Host $linha
                    }
                }
            }
            if ($processo.HasExited) {
                if ($Perfil -eq 'executor' -and $processo.ExitCode -eq 0 -and !$executorConfirmado) {
                    Write-Host 'SAIDA_NODE=0'
                    Write-Host 'SAIDA_RUNNER=1'
                } else {
                    Write-Host "SAIDA_RUNNER=$($processo.ExitCode)"
                }
                if ($processo.ExitCode -eq -1073741510) { Write-Host 'IPC_INTERRUPCAO=STATUS_CONTROL_C_EXIT' }
            }
            $processo.Dispose()
        }
    }
}
