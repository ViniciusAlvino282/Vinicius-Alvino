[CmdletBinding(DefaultParameterSetName = 'Selecionados')]
param(
    [Parameter(ParameterSetName = 'Selecionados')]
    [string[]] $Modo = @('ensaiar-workers-candidato', 'integracao-appsmith-runtime'),

    [Parameter(Mandatory, ParameterSetName = 'Todos')]
    [switch] $Todos,

    [Parameter(Mandatory, ParameterSetName = 'Listar')]
    [Parameter(ParameterSetName = 'Operacional')]
    [switch] $Listar,

    [Parameter(Mandatory, ParameterSetName = 'Operacional')]
    [ValidateSet('crm', 'comercial', 'workers')]
    [string[]] $ModuloOperacional,

    [Parameter(Mandatory, ParameterSetName = 'ListarOperacional')]
    [switch] $ListarModulosOperacionais,

    [string] $DiretorioLogs = 'C:\Projetos\Magika-CRM\logs',
    [string] $Node = 'node'
)

$ErrorActionPreference = 'Stop'
$repo = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
$workflow = Join-Path $repo '.github/workflows/homologacao-catalogo-etapa15.yml'
$matriz = [regex]::Match((Get-Content -Raw -LiteralPath $workflow), '(?m)^\s+modo:\s*\[([^\r\n\]]+)\]')
$modosCI = @($matriz.Groups[1].Value -split ',\s*' | ForEach-Object { $_.Trim() })
if ($modosCI.Count -ne 16 -or ($modosCI | Where-Object { $_ -cnotmatch '^[a-z]+(?:-[a-z]+)*$' }) -or
    @($modosCI | Select-Object -Unique).Count -ne $modosCI.Count) {
    throw '[ERRO] A matriz do workflow deve conter 16 modos de homologação distintos.'
}
$modulosOperacionais = [ordered]@{
    crm = @('integracao-appsmith-runtime', 'ensaiar-pacote-crm')
    comercial = @('ensaiar-workers-candidato', 'concorrencia-renovacao', 'integracao-composicao')
    workers = @('ensaiar-workers-candidato', 'concorrencia-compensacao', 'concorrencia-correlacao', 'integracao-composicao')
}
if ($ListarModulosOperacionais) {
    foreach ($nome in $modulosOperacionais.Keys) {
        Write-Output ('{0}: {1}' -f $nome, ($modulosOperacionais[$nome] -join ', '))
    }
    return
}
if ($ModuloOperacional) {
    $Modo = @($ModuloOperacional | ForEach-Object { $modulosOperacionais[$_] } | Select-Object -Unique)
}
if ($Todos) { $Modo = $modosCI }
if ($Listar -and !$ModuloOperacional) { $Modo = $modosCI }
if (!$Modo.Count -or @($Modo | Where-Object { $_ -cnotin $modosCI }).Count -or
    @($Modo | Select-Object -Unique).Count -ne $Modo.Count) {
    throw '[ERRO] Selecione modos distintos da matriz. Use -Listar para consultar os nomes disponíveis.'
}
if ($Listar) {
    $Modo
    return
}

$nodeExe = (Get-Command $Node -CommandType Application).Source
$versaoNode = & $nodeExe --version
if ($LASTEXITCODE -ne 0) { throw 'Falha ao consultar a versao do Node.' }
$endpoint = $env:DOCKER_HOST
if ($env:DOCKER_CONTEXT -or !$endpoint) {
    $endpoint = docker context inspect --format '{{.Endpoints.docker.Host}}'
    if ($LASTEXITCODE -ne 0) { throw 'Falha ao identificar o contexto Docker.' }
}
if ($endpoint -cnotmatch '^npipe:/{4}\./pipe/(docker_engine|dockerDesktopLinuxEngine)$') {
    throw 'O executor exige o Docker local do Windows via named pipe.'
}
$dockerServer = docker version --format '{{.Server.Version}}/{{.Server.Os}}'
if ($LASTEXITCODE -ne 0 -or $dockerServer -cnotmatch '/linux$') {
    throw 'O executor exige acesso ao engine Docker Linux.'
}

$logs = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($DiretorioLogs)
if ($logs -eq $repo -or $logs.StartsWith($repo + '\', [StringComparison]::OrdinalIgnoreCase)) {
    throw 'Escolha um diretorio de logs fora do repositorio.'
}
$rodada = Join-Path $logs ('catalogo-local-{0}-{1}' -f (Get-Date -Format 'yyyyMMdd-HHmmss'), [guid]::NewGuid().ToString('N').Substring(0,8))
$null = New-Item -ItemType Directory -Path $rodada
$commit = git -C $repo rev-parse HEAD
if ($LASTEXITCODE -ne 0) { throw 'Falha ao identificar o HEAD.' }
$alteracoes = @(git -C $repo status --porcelain)
if ($LASTEXITCODE -ne 0) { throw 'Falha ao conferir a arvore de trabalho.' }
Write-Host '[INFO] Magika CRM | Laboratório descartável | Catálogo PostgreSQL | Homologação'
Write-Host "[OK] Ambiente validado. Node $versaoNode, Docker $dockerServer, revisão Git $commit."
Write-Host "[INFO] Diretório de evidências da homologação: $rodada"

$h1Anterior = $env:MAGIKA_H1_SOMENTE_BACKEND
$resultados = @()
$tempoTotal = [Diagnostics.Stopwatch]::StartNew()
try {
    $env:MAGIKA_H1_SOMENTE_BACKEND = 'SIM'
    foreach ($atual in $Modo) {
        $saida = Join-Path $rodada "$atual.stdout.log"
        $erros = Join-Path $rodada "$atual.stderr.log"
        $argumentos = @('database/tests/run_catalogo_crm_etapa14.mjs', "--$atual")
        $nomeEvidencia = switch ($atual) {
            'ensaiar-reversao-candidata' { 'reversao.json' }
            'ensaiar-pacote-crm' { 'autorizacao-appsmith.json' }
        }
        if ($nomeEvidencia) { $argumentos += '"' + (Join-Path $rodada $nomeEvidencia) + '"' }

        Write-Host "[INFO] Modo de homologação em execução: $atual."
        $relogio = [Diagnostics.Stopwatch]::StartNew()
        $processo = Start-Process -FilePath $nodeExe -ArgumentList $argumentos -WorkingDirectory $repo `
            -RedirectStandardOutput $saida -RedirectStandardError $erros -WindowStyle Hidden -Wait -PassThru
        $relogio.Stop()
        $duracao = [Math]::Round($relogio.Elapsed.TotalSeconds, 2)
        $falhas = @()
        if ($processo.ExitCode -ne 0) {
            $falhas = @(Select-String -LiteralPath @($saida, $erros) -AllMatches -Pattern (
                'SQLSTATE[ :]+[0-9A-Z]{5}|ERROR:\s+[0-9A-Z]{5}:|ERROR:|AssertionError \[ERR_ASSERTION\]|' +
                '\b(?:ECONNREFUSED|ETIMEDOUT|ENOENT|EPERM|EACCES|ERR_[A-Z_]+)\b|\b\w+\.mjs:\d+:\d+'
            ) | ForEach-Object { $_.Matches.Value } | Select-Object -Unique -Last 10)
            if (!$falhas.Count) { $falhas = @('Consulte os logs do modo.') }
        }

        $resultados += [pscustomobject]@{
            modo = $atual
            duracao_s = $duracao
            exit_code = $processo.ExitCode
            falhas = $falhas
            stdout = "$atual.stdout.log"
            stderr = "$atual.stderr.log"
        }
        [pscustomobject]@{
            commit = $commit
            arvore_limpa = $alteracoes.Count -eq 0
            modulos_operacionais = @($ModuloOperacional | Select-Object -Unique)
            modos_selecionados = @($Modo)
            duracao_total_s = [Math]::Round($tempoTotal.Elapsed.TotalSeconds, 2)
            concluido = $resultados.Count -eq $Modo.Count
            aprovados = @($resultados | Where-Object exit_code -eq 0).Count
            reprovados = @($resultados | Where-Object exit_code -ne 0).Count
            node = $versaoNode
            docker = $dockerServer
            somente_backend = $true
            resultados = $resultados
        } | ConvertTo-Json -Depth 5 | Set-Content -Encoding UTF8 -LiteralPath (Join-Path $rodada 'resultado.json')
        $prefixo = if ($processo.ExitCode -eq 0) { '[OK]' } else { '[ERRO]' }
        Write-Host ('{0} Modo {1}. Código de saída {2}. Duração {3:N2} segundos. {4}' -f $prefixo, $atual, $processo.ExitCode, $duracao, ($falhas -join ', '))
    }
} finally {
    $env:MAGIKA_H1_SOMENTE_BACKEND = $h1Anterior
}

$falhos = @($resultados | Where-Object { $_.exit_code -ne 0 }).Count
$prefixoResumo = if ($falhos -eq 0) { '[SUCESSO]' } else { '[ERRO]' }
Write-Host ("{0} Homologação concluída. Modos aprovados: {1}/{2}. Modos com falha: {3}." -f $prefixoResumo, ($resultados.Count - $falhos), $resultados.Count, $falhos)
Write-Host '[BLOQUEADO] Liberação para produção: NO-GO.'
if ($falhos) { exit 1 }
exit 0
