# PowerShell 5.1+; somente leitura. Execute na raiz do repositorio.
param([Parameter(Mandatory=$true)][string]$CaFile,[switch]$Coletar,[switch]$M08,[ValidateSet('Direta','SessionPooler')][string]$Conexao='Direta')
$ErrorActionPreference = 'Stop'
if ($Conexao -eq 'SessionPooler' -and -not $Coletar) {
    $referencia = [Environment]::GetEnvironmentVariable('MAGIKA_PREFLIGHT_REFERENCIA', 'Process')
    if ([string]::IsNullOrWhiteSpace($referencia) -or -not (Test-Path -LiteralPath $referencia -PathType Leaf)) {
        throw 'Session Pooler para comparacao exige a referencia operacional revisada.'
    }
}
$root = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSScriptRoot))
$script = Join-Path $PSScriptRoot 'verificar-servidor-implantacao.mjs'
if (-not (Test-Path -LiteralPath $script -PathType Leaf)) { throw 'Script preflight ausente.' }
$ca = (Resolve-Path -LiteralPath $CaFile).Path
if (-not (Test-Path -LiteralPath $ca -PathType Leaf)) { throw 'CA deve ser um arquivo.' }
$names = @('MAGIKA_PROJECT_REF','MAGIKA_API_URL','MAGIKA_DB_HOST','MAGIKA_DB_PORT','MAGIKA_DB_NAME','MAGIKA_DB_USER','MAGIKA_DB_TLS_MODE','MAGIKA_DB_CA_FILE','MAGIKA_DB_PASSWORD','MAGIKA_PREFLIGHT_REFERENCIA')
$old = @{}
foreach ($name in $names) { $old[$name] = [Environment]::GetEnvironmentVariable($name, 'Process') }
$ptr = [IntPtr]::Zero
$secure = $null
try {
    $env:MAGIKA_PROJECT_REF = 'zdxrznerbxxdxdhlhmle'
    $env:MAGIKA_API_URL = 'https://zdxrznerbxxdxdhlhmle.supabase.co/'
    $env:MAGIKA_DB_HOST = if ($Conexao -eq 'SessionPooler') { 'aws-1-us-west-2.pooler.supabase.com' } else { 'db.zdxrznerbxxdxdhlhmle.supabase.co' }
    $env:MAGIKA_DB_PORT = '5432'
    $env:MAGIKA_DB_NAME = 'postgres'
    $env:MAGIKA_DB_USER = if ($Conexao -eq 'SessionPooler') { 'postgres.zdxrznerbxxdxdhlhmle' } else { 'postgres' }
    $env:MAGIKA_DB_TLS_MODE = 'verify-full'
    $env:MAGIKA_DB_CA_FILE = $ca
    $secure = Read-Host 'Senha administrativa do banco (nao sera exibida)' -AsSecureString
    if ($secure.Length -eq 0) { throw 'Senha vazia.' }
    $ptr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
    $env:MAGIKA_DB_PASSWORD = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($ptr)
    $opcoesPreflight = @()
    if ($Coletar) { $opcoesPreflight += '--coleta' }
    if ($M08) { $opcoesPreflight += '--m08' }
    & node $script @opcoesPreflight
    if ($Coletar -and $LASTEXITCODE -eq 2) {
        Write-Host 'COLETA CONCLUIDA: AGUARDANDO_REVISAO_INDEPENDENTE. Nenhuma autorizacao de implantacao foi concedida.'
        $global:LASTEXITCODE = 2
        return
    }
    if ($LASTEXITCODE -ne 0) { throw 'Preflight reprovado. Nao implantar.' }
} finally {
    foreach ($name in $names) { [Environment]::SetEnvironmentVariable($name, $old[$name], 'Process') }
    if ($ptr -ne [IntPtr]::Zero) { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($ptr) }
    if ($null -ne $secure) { $secure.Dispose() }
}
