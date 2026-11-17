[CmdletBinding()]
param(
    [string]$DatabaseUrl = $env:MAGIKA_LOCAL_DATABASE_URL
)

$ErrorActionPreference = "Stop"
Set-StrictMode -Version Latest

if ([string]::IsNullOrWhiteSpace($DatabaseUrl)) {
    throw "Defina MAGIKA_LOCAL_DATABASE_URL para apontar exclusivamente ao PostgreSQL local isolado."
}

$psqlCommand = Get-Command psql -ErrorAction Stop
$psql = $psqlCommand.Source
$testDir = $PSScriptRoot
$migrationDir = Join-Path (Split-Path $testDir -Parent) "migrations"

function Invoke-PsqlFile {
    param([Parameter(Mandatory = $true)][string]$FilePath)

    if (-not (Test-Path -LiteralPath $FilePath)) {
        throw "Arquivo SQL nao encontrado: $FilePath"
    }

    Write-Host "Executando: $FilePath"
    & $psql --no-psqlrc --set ON_ERROR_STOP=1 --dbname $DatabaseUrl --file $FilePath
    if ($LASTEXITCODE -ne 0) {
        throw "psql retornou codigo $LASTEXITCODE ao executar $FilePath"
    }
}

$versionText = & $psql --no-psqlrc --dbname $DatabaseUrl --tuples-only --no-align --command "SHOW server_version_num;"
if ($LASTEXITCODE -ne 0) {
    throw "Nao foi possivel conectar ao PostgreSQL informado."
}

$version = [int](("$versionText").Trim())
if ($version -lt 170000) {
    throw "PostgreSQL 17 ou superior e necessario para reproduzir o schema e seus grants MAINTAIN. Versao detectada: $version"
}

$publicObjects = & $psql --no-psqlrc --dbname $DatabaseUrl --tuples-only --no-align --command "SELECT count(*) FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace WHERE n.nspname = 'public' AND c.relkind IN ('r','p','v','m');"
if ($LASTEXITCODE -ne 0) {
    throw "Falha ao verificar se o banco local esta vazio."
}

if ([int](("$publicObjects").Trim()) -ne 0) {
    throw "O schema public nao esta vazio. O runner nao apaga nem sobrescreve objetos; use um banco local novo."
}

Write-Host "Banco local vazio confirmado. Nenhum comando sera enviado ao Supabase remoto."

Invoke-PsqlFile (Join-Path $testDir "schema_base_supabase.sql")
Invoke-PsqlFile (Join-Path $testDir "patch_indices_17211011.sql")
Invoke-PsqlFile (Join-Path $testDir "seed_legacy_grupo.sql")
Invoke-PsqlFile (Join-Path $migrationDir "20261119210000_criacao_grupo_whatsapp_por_turma.sql")
Invoke-PsqlFile (Join-Path $testDir "assert_legacy_group_backfill.sql")
Invoke-PsqlFile (Join-Path $migrationDir "20261119220000_concessoes_confirmacao_reconciliacao_v2.sql")

Invoke-PsqlFile (Join-Path $testDir "criacao_grupo_whatsapp.sql")
Invoke-PsqlFile (Join-Path $testDir "concessoes_grupos_whatsapp.sql")
Invoke-PsqlFile (Join-Path $testDir "cleanup_legacy_grupo.sql")

Write-Host "SUCESSO: schema-base, backfill, migrations pendentes e testes SQL executados no PostgreSQL local."
