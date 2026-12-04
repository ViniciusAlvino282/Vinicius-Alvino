# PowerShell 5.1+; somente leitura. Execute na raiz do repositorio.
param([Parameter(Mandatory=$true)][string]$CaFile,[switch]$Coletar,[ValidateSet('Direta','SessionPooler')][string]$Conexao='Direta')
$ErrorActionPreference = 'Stop'
if ($Conexao -eq 'SessionPooler' -and -not $Coletar) { throw '[BLOQUEADO] A conexão via Session Pooler é permitida somente para coleta de evidências.' }
$root = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSScriptRoot))
$script = Join-Path $PSScriptRoot 'verificar-servidor-implantacao.mjs'
if (-not (Test-Path -LiteralPath $script -PathType Leaf)) { throw '[ERRO] O executor de validação prévia está ausente.' }
$ca = (Resolve-Path -LiteralPath $CaFile).Path
if (-not (Test-Path -LiteralPath $ca -PathType Leaf)) { throw '[ERRO] Informe um arquivo de certificado da autoridade certificadora para a validação TLS.' }
$names = @('MAGIKA_PROJECT_REF','MAGIKA_API_URL','MAGIKA_DB_HOST','MAGIKA_DB_PORT','MAGIKA_DB_NAME','MAGIKA_DB_USER','MAGIKA_DB_TLS_MODE','MAGIKA_DB_CA_FILE','MAGIKA_DB_PASSWORD','MAGIKA_PREFLIGHT_REFERENCIA')
$old = @{}
foreach ($name in $names) { $old[$name] = [Environment]::GetEnvironmentVariable($name, 'Process') }
$ptr = [IntPtr]::Zero
$secure = $null
try {
    $operacao = if ($Coletar) { 'Coleta de evidências' } else { 'Validação prévia do destino' }
    Write-Host "[INFO] Magika CRM | Destino de implantação | Administração do banco | $operacao"
    $env:MAGIKA_PROJECT_REF = 'zdxrznerbxxdxdhlhmle'
    $env:MAGIKA_API_URL = 'https://zdxrznerbxxdxdhlhmle.supabase.co/'
    $env:MAGIKA_DB_HOST = if ($Conexao -eq 'SessionPooler') { 'aws-1-us-west-2.pooler.supabase.com' } else { 'db.zdxrznerbxxdxdhlhmle.supabase.co' }
    $env:MAGIKA_DB_PORT = '5432'
    $env:MAGIKA_DB_NAME = 'postgres'
    $env:MAGIKA_DB_USER = if ($Conexao -eq 'SessionPooler') { 'postgres.zdxrznerbxxdxdhlhmle' } else { 'postgres' }
    $env:MAGIKA_DB_TLS_MODE = 'verify-full'
    $env:MAGIKA_DB_CA_FILE = $ca
    $secure = Read-Host '[INFO] Informe a senha administrativa do banco. A entrada será ocultada' -AsSecureString
    if ($secure.Length -eq 0) { throw '[BLOQUEADO] Senha administrativa obrigatória.' }
    $ptr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
    $env:MAGIKA_DB_PASSWORD = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($ptr)
    if ($Coletar) { & node $script --coleta } else { & node $script }
    if ($LASTEXITCODE -ne 0) { throw '[ERRO] A validação do destino falhou. Liberação para produção: NO-GO.' }
    Write-Host "[OK] $operacao concluída em modo somente leitura."
    Write-Host '[BLOQUEADO] Liberação para produção: NO-GO.'
} finally {
    foreach ($name in $names) { [Environment]::SetEnvironmentVariable($name, $old[$name], 'Process') }
    if ($ptr -ne [IntPtr]::Zero) { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($ptr) }
    if ($null -ne $secure) { $secure.Dispose() }
}
