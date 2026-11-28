[CmdletBinding()]
param(
    [Parameter(Mandatory=$true)][string]$Original,
    [Parameter(Mandatory=$true)][string]$Diretorio,
    [Parameter(Mandatory=$true)][ValidatePattern('^magika_login_[a-z0-9_]+$')][string]$Login,
    [Parameter(Mandatory=$true)][ValidatePattern('^magika_[a-z0-9_]+$')][string]$Banco,
    [Parameter(Mandatory=$true)][string]$EnderecoAutoridade
)

$ErrorActionPreference = 'Stop'
$ip = $null
if (![Net.IPAddress]::TryParse($EnderecoAutoridade,[ref]$ip) -or $ip.ToString() -cne $EnderecoAutoridade -or
    $EnderecoAutoridade.Contains('%')) {
    throw 'Informe apenas o endereço canônico observado pelo PostgreSQL.'
}
$prefixo = if ($ip.AddressFamily -eq [Net.Sockets.AddressFamily]::InterNetwork) {32} else {128}
$origem = (Get-Item -LiteralPath $Original).FullName
$destino = (Get-Item -LiteralPath $Diretorio).FullName
$candidato = Join-Path $destino 'hba-candidato.conf'
$rollback = Join-Path $destino 'hba-rollback.conf'
foreach ($arquivo in @($candidato,$rollback)) {
    if (Test-Path -LiteralPath $arquivo) { throw "Arquivo de preparação já existe: $arquivo" }
}
$linhas = @(
    '# Magika etapa 14: escopo explícito para o login delegado.',
    "local all `"$Login`" reject",
    "local replication `"$Login`" reject",
    "host `"$Banco`" `"$Login`" $EnderecoAutoridade/$prefixo scram-sha-256",
    "host all `"$Login`" 0.0.0.0/0 reject",
    "host all `"$Login`" ::/0 reject",
    "host replication `"$Login`" 0.0.0.0/0 reject",
    "host replication `"$Login`" ::/0 reject"
)
$utf8 = [Text.UTF8Encoding]::new($false)
$base = [IO.File]::ReadAllText($origem,$utf8)
Copy-Item -LiteralPath $origem -Destination $rollback
[IO.File]::WriteAllText($candidato,($linhas -join "`n")+"`n"+$base,$utf8)
Get-FileHash -LiteralPath @($origem,$candidato,$rollback) -Algorithm SHA256
