[CmdletBinding()]
param(
    [switch]$SomenteVerificar
)
$ErrorActionPreference = 'Stop'
$repo = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..\..')).ProviderPath
$branch = & git -C $repo branch --show-current
if ($LASTEXITCODE -or $branch -cne 'codex/continuidade-etapa14') { throw 'Branch incorreta.' }
$fixos = [ordered]@{
    'package.json' = 'F36E6E643CDEF2CC0DE62665742566CCAF2EB9C9580B145C9C04D01C5381721B'
    'src/transporteWhatsAppSimulado.js' = '92B601BA8298875F6C739668CBA46C1F8181EF4AEFAAAB0736FF0B451CD5A91F'
    'database/admin/iniciar-node-protegido-etapa14.ps1' = '11140C7AE4E3CABBFD26862622247BB1F60EA6C8C8A55BFB597802249DB316A6'
    'database/admin/ipc-protegido-etapa14.cs' = '82B604F8644B43FBFC044E120B0E5CBD5CEA4256D69CA70EA73F6AD2274037B2'
    'database/admin/ensaiar-ipc-etapa14.mjs' = 'B981F7423BA58D7EF6AD602CE27C661EBC4D501DD4ABC10553BD953DAF36A563'
    'database/admin/coordenar-ipc-protegido-etapa14.ps1' = '494D031E19191D950F5E77D0E9F307D85AE7093E3DA976E248A1819A151FED96'
    'database/admin/coletar-ipc-protegido-etapa14.ps1' = '18982082707DCA085BA8158EAE6A2403A7356A58823F15A6BC51C25BD2C88F64'
    'database/admin/observar-processo-ipc-etapa14.ps1' = '9F1BA0E7EBF313E86FADDDDA86FAFB39DAAF1CC0149AD3E088DB7E86310D4737'
    'database/admin/classificar-ipc-protegido-etapa14.mjs' = '88BFA5509B906C592A17B7BE4846D0882BD263C77E575D4001F50D6944BE8FEA'
    'database/admin/diagnosticar-processos-etapa14.ps1' = '0D43D777E6AD017EEDE416C4FC33F945EC132040AFABCE2D992FF9F501795347'
}
$arquivos = @($fixos.Keys)
$revisados = $arquivos + @(
    'database/admin/publicar-ipc-protegido-etapa14.ps1',
    'database/admin/testar-ipc-protegido-local.ps1',
    'database/admin/sondar-bootstrap-ipc-etapa14.ps1',
    'database/admin/isolamento-processos-etapa14.md',
    'test/classificarIpcProtegidoEtapa14.test.js',
    'test/ensaiarIpcEtapa14.test.js'
)
$statusGit = @(& git -C $repo -c core.quotePath=false status --porcelain=v1 --untracked-files=all)
if ($LASTEXITCODE) { throw 'Estado Git indisponivel.' }
foreach ($linha in $statusGit) {
    if ($linha.Substring(0,2) -notin @(' M','??') -or $linha.Substring(3) -cnotin $revisados) {
        throw "Workspace contem alteracao fora da revisao: $linha"
    }
}
$node = 'C:\Program Files\nodejs\node.exe'
if (!(Test-Path -LiteralPath $node -PathType Leaf)) { throw 'Node do launcher indisponivel.' }
$hashes = @{}
foreach ($relativo in $arquivos) {
    $origem = Get-Item -LiteralPath (Join-Path $repo $relativo) -Force
    if ($origem.PSIsContainer -or ($origem.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        throw "Dependencia invalida: $relativo"
    }
    $hashes[$relativo] = (Get-FileHash -LiteralPath $origem.FullName -Algorithm SHA256).Hash
}
$seguranca = Join-Path $repo 'database/admin/seguranca-etapa14.ps1'
$helper = Get-Item -LiteralPath $seguranca -Force
if ($helper.PSIsContainer -or ($helper.Attributes -band [IO.FileAttributes]::ReparsePoint) -or
    (Get-FileHash -LiteralPath $seguranca -Algorithm SHA256).Hash -cne '275BCD34DF473D0E0BCEEC5747C1345C77AB704C8E4C076102B373F20C3FBC92') { throw 'Funcao de seguranca divergente.' }
foreach ($relativo in $arquivos) {
    if ($hashes[$relativo] -cne $fixos[$relativo]) { throw "SHA-256 da origem divergente: $relativo" }
}
if ($SomenteVerificar) {
    foreach ($relativo in $arquivos) { [pscustomobject]@{ Arquivo=$relativo; SHA256=$hashes[$relativo] } }
    return
}

$id = [Security.Principal.WindowsIdentity]::GetCurrent()
$principal = [Security.Principal.WindowsPrincipal]::new($id)
if (!$principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { throw 'Use PowerShell administrativo.' }
. $seguranca
$codigo = 'C:\ProgramData\Magika\IntegracaoEtapa14\codigo'
$destino = Join-Path $codigo 'ipc-protegido-v3'
$tipoSid = [Security.Principal.SecurityIdentifier]
$administracao = @('S-1-5-18','S-1-5-32-544')
$dedicados = @(foreach ($conta in 'magika_autoridade14','magika_executor14') {
    [Security.Principal.NTAccount]::new([Environment]::MachineName,$conta).Translate($tipoSid).Value
})
function Get-DaclPublicacao([string]$Caminho) {
    $item = Get-Item -LiteralPath $Caminho -Force
    if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "Ponto de redirecionamento: $Caminho" }
    $acl = Get-Acl -LiteralPath $Caminho
    $sd = [Security.AccessControl.RawSecurityDescriptor]::new($acl.Sddl)
    if (!$acl.AreAccessRulesCanonical -or $null -eq $sd.DiscretionaryAcl) { throw "DACL invalida: $Caminho" }
    foreach ($ace in $sd.DiscretionaryAcl) {
        if ($ace -isnot [Security.AccessControl.CommonAce] -or $ace.IsCallback -or
            $ace.AceType -notin @('AccessAllowed','AccessDenied')) { throw "ACE nao suportada: $Caminho" }
    }
    $acl
}
function Assert-CodigoRx([string]$Caminho) {
    $acl = Get-DaclPublicacao $Caminho
    if ($acl.GetOwner($tipoSid).Value -notin $administracao) { throw "Proprietario invalido: $Caminho" }
    $rx = [long][Security.AccessControl.FileSystemRights]::ReadAndExecute
    $permitido = $rx -bor [long][Security.AccessControl.FileSystemRights]::Synchronize
    $rxPorSid = @{}
    foreach ($sid in $dedicados) { $rxPorSid[$sid] = [long]0 }
    foreach ($ace in $acl.GetAccessRules($true,$true,$tipoSid)) {
        $sid = $ace.IdentityReference.Value
        $mascara = [long]$ace.FileSystemRights
        if ($ace.AccessControlType -eq 'Allow' -and $sid -notin $administracao -and
            ($mascara -band (-bnot $permitido))) { throw "Concessao alem de RX: $Caminho ($sid)" }
        if ($ace.PropagationFlags -band [Security.AccessControl.PropagationFlags]::InheritOnly) { continue }
        if ($ace.AccessControlType -eq 'Deny') {
            if ($mascara -band ($permitido -bor [long]2952790016)) { throw "Negacao potencial de RX: $Caminho ($sid)" }
        } elseif ($rxPorSid.ContainsKey($sid)) { $rxPorSid[$sid] = $rxPorSid[$sid] -bor $mascara }
    }
    foreach ($sid in $dedicados) {
        if (($rxPorSid[$sid] -band $rx) -ne $rx) { throw "RX nao demonstrado: $Caminho ($sid)" }
    }
}
for ($p = [IO.DirectoryInfo]::new($codigo); $null -ne $p; $p = $p.Parent) {
    $null = Get-DaclPublicacao $p.FullName
}
Test-CaminhoAdministrativoEtapa14 -Caminho $codigo
Assert-CodigoRx $codigo
if (Test-Path -LiteralPath $destino) { throw "Destino ja existe: $destino" }
$null = New-Item -ItemType Directory -Path $destino
$diretorios = @($destino)
foreach ($subdiretorio in 'database','database\admin','src') {
    $sub = Join-Path $destino $subdiretorio
    Test-CaminhoAdministrativoEtapa14 -Caminho (Split-Path -Parent $sub)
    Assert-CodigoRx (Split-Path -Parent $sub)
    $null = New-Item -ItemType Directory -Path $sub
    $diretorios += $sub
    Test-CaminhoAdministrativoEtapa14 -Caminho $sub
    Assert-CodigoRx $sub
}
foreach ($relativo in $arquivos) {
    $origem = Join-Path $repo $relativo
    $alvo = Join-Path $destino $relativo
    [IO.File]::Copy($origem,$alvo,$false)
}
$inventario = @(foreach ($relativo in $arquivos) {
    $origem = Join-Path $repo $relativo
    $alvo = Join-Path $destino $relativo
    Assert-CodigoRx $alvo
    $hash = (Get-FileHash -LiteralPath $alvo -Algorithm SHA256).Hash
    if ($hash -cne $fixos[$relativo] -or
        (Get-FileHash -LiteralPath $origem -Algorithm SHA256).Hash -cne $fixos[$relativo]) {
        throw "SHA-256 divergente: $relativo"
    }
    [pscustomobject]@{ Arquivo=$relativo; SHA256=$hash }
})
foreach ($pasta in $diretorios) {
    Test-CaminhoAdministrativoEtapa14 -Caminho $pasta
    Assert-CodigoRx $pasta
    $esperados = @($diretorios | Where-Object { $_ -ne $pasta -and (Split-Path -Parent $_) -ieq $pasta })
    $esperados += @($arquivos | ForEach-Object { [IO.Path]::GetFullPath((Join-Path $destino $_)) } |
        Where-Object { (Split-Path -Parent $_) -ieq $pasta })
    $itens = @(Get-ChildItem -LiteralPath $pasta -Force | ForEach-Object FullName)
    if ($itens.Count -ne $esperados.Count -or @($itens | Where-Object { $_ -notin $esperados }).Count) {
        throw "Inventario divergente: $pasta"
    }
}
$relatorioAcl = @(foreach ($caminho in ($diretorios + @($arquivos | ForEach-Object { Join-Path $destino $_ }))) {
    $acl = Get-Acl -LiteralPath $caminho
    [pscustomobject]@{ Caminho=$caminho; Proprietario=$acl.Owner; SDDL=$acl.Sddl }
})
$inventario
$relatorioAcl
Write-Output "Publicacao validada: $destino"
