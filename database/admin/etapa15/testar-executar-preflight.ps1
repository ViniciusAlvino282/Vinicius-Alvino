# Exercita uma copia do launcher, sem rede, sem Node real e sem credenciais reais.
$ErrorActionPreference = 'Stop'
$source = Join-Path $PSScriptRoot 'executar-preflight.ps1'
$tokens = $null
$errors = $null
$null = [System.Management.Automation.Language.Parser]::ParseFile($source,[ref]$tokens,[ref]$errors)
if ($errors.Count -ne 0) { throw ($errors | Out-String) }
$names = @('MAGIKA_PROJECT_REF','MAGIKA_API_URL','MAGIKA_DB_HOST','MAGIKA_DB_PORT','MAGIKA_DB_NAME','MAGIKA_DB_USER','MAGIKA_DB_TLS_MODE','MAGIKA_DB_CA_FILE','MAGIKA_DB_PASSWORD')
$original = @{}
foreach ($name in $names) { $original[$name] = [Environment]::GetEnvironmentVariable($name,'Process') }
$root = Join-Path ([IO.Path]::GetTempPath()) ('magika-preflight-test-' + [guid]::NewGuid().ToString('N'))
$results = @()
$oldExit = Get-Variable LASTEXITCODE -Scope Global -ErrorAction SilentlyContinue
$hadExit = $null -ne $oldExit
if ($hadExit) { $savedExit = $oldExit.Value }
try {
  $null = New-Item -ItemType Directory -Path $root
  $launcher = Join-Path $root 'executar-preflight.ps1'
  Copy-Item -LiteralPath $source -Destination $launcher
  $dummy = Join-Path $root 'verificar-servidor-implantacao.mjs'
  # Even if the node mock were bypassed, the dummy cannot connect anywhere.
  Set-Content -LiteralPath $dummy -Value 'throw new Error("TEST ONLY: real Node execution forbidden")'
  $ca = Join-Path $root 'test-ca.crt'
  Set-Content -LiteralPath $ca -Value 'synthetic fixture, not a certificate'
  $state = @{ mode='ok'; nodeCalls=0; prompts=0; ca=$ca; dummy=$dummy }
  function Read-Host {
    param([string]$Prompt,[switch]$AsSecureString)
    if (-not $AsSecureString) { throw 'Expected SecureString prompt' }
    $state.prompts++
    if ($state.mode -eq 'prompt-failure') { throw 'Synthetic prompt failure' }
    if ($state.mode -eq 'empty') { return (New-Object System.Security.SecureString) }
    return (ConvertTo-SecureString 'synthetic-test-only' -AsPlainText -Force)
  }
  function node {
    param([string]$path)
    $state.nodeCalls++
    if ($path -ne $state.dummy -or $env:MAGIKA_DB_CA_FILE -ne $state.ca -or
        $env:MAGIKA_DB_PASSWORD -ne 'synthetic-test-only' -or
        $env:MAGIKA_DB_TLS_MODE -ne 'verify-full' -or
        $env:MAGIKA_DB_PORT -ne '5432') { throw 'Unexpected child-process environment' }
    $pool = $state.mode -eq 'pooler'
    $hostExpected = if ($pool) { 'aws-1-us-west-2.pooler.supabase.com' } else { 'db.zdxrznerbxxdxdhlhmle.supabase.co' }
    $userExpected = if ($pool) { 'postgres.zdxrznerbxxdxdhlhmle' } else { 'postgres' }
    if ($env:MAGIKA_DB_HOST -ne $hostExpected -or $env:MAGIKA_DB_USER -ne $userExpected) { throw 'Unexpected destination' }
    if ($pool -and $args[0] -ne '--coleta') { throw 'Expected collection mode' }
    if ($state.mode -eq 'node-throw') { throw 'Synthetic node exception' }
    if ($state.mode -eq 'node-failure') { $global:LASTEXITCODE = 17 } else { $global:LASTEXITCODE = 0 }
  }
  foreach ($case in @(
    @{name='ok'; failure=$false; calls=1; prompts=1},
    @{name='pooler'; failure=$false; calls=1; prompts=1},
    @{name='pooler-no-collection'; failure=$true; calls=0; prompts=0},
    @{name='node-failure'; failure=$true; calls=1; prompts=1},
    @{name='node-throw'; failure=$true; calls=1; prompts=1},
    @{name='empty'; failure=$true; calls=0; prompts=1},
    @{name='prompt-failure'; failure=$true; calls=0; prompts=1},
    @{name='missing-ca'; failure=$true; calls=0; prompts=0},
    @{name='directory-ca'; failure=$true; calls=0; prompts=0},
    @{name='missing-script'; failure=$true; calls=0; prompts=0}
  )) {
    $expected = @{}
    for ($i=0; $i -lt $names.Count; $i++) {
      $name = $names[$i]
      $value = if ($i % 2 -eq 0) { 'prior-synthetic-' + $i } else { $null }
      [Environment]::SetEnvironmentVariable($name,$value,'Process')
      $expected[$name] = [Environment]::GetEnvironmentVariable($name,'Process')
    }
    $state.mode = $case.name
    $state.nodeCalls = 0
    $state.prompts = 0
    $target = $ca
    if ($case.name -eq 'missing-ca') { $target = Join-Path $root 'absent.crt' }
    if ($case.name -eq 'directory-ca') { $target = $root }
    if ($case.name -eq 'missing-script') { Remove-Item -LiteralPath $dummy }
    $failed = $false
    try {
      if ($case.name -eq 'pooler') { & $launcher -CaFile $target -Conexao SessionPooler -Coletar }
      elseif ($case.name -eq 'pooler-no-collection') { & $launcher -CaFile $target -Conexao SessionPooler }
      else { & $launcher -CaFile $target }
    } catch { $failed = $true }
    if ($failed -ne $case.failure -or $state.nodeCalls -ne $case.calls -or $state.prompts -ne $case.prompts) {
      throw ('Unexpected outcome: ' + $case.name)
    }
    foreach ($name in $names) {
      if ([Environment]::GetEnvironmentVariable($name,'Process') -cne $expected[$name]) { throw ('Environment not restored: ' + $name) }
    }
    $results += @{ scenario=$case.name; success=$true }
    Write-Host ('PASS ' + $case.name)
  }
  $output = Join-Path (Get-Location).Path 'evidencias-powershell'
  $null = New-Item -ItemType Directory -Force -Path $output
  @{commit=$env:GITHUB_SHA; version=$PSVersionTable.PSVersion.ToString(); scope='functional-mocked'; cases=$results} |
    ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $output 'resultado.json')
} finally {
  foreach ($name in $names) { [Environment]::SetEnvironmentVariable($name,$original[$name],'Process') }
  if ($hadExit) { $global:LASTEXITCODE = $savedExit } else { Remove-Variable LASTEXITCODE -Scope Global -ErrorAction SilentlyContinue }
  if (Test-Path -LiteralPath $root) { Remove-Item -LiteralPath $root -Recurse -Force }
}
