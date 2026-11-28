[CmdletBinding(SupportsShouldProcess=$true,ConfirmImpact='High')]
param(
    [Parameter(Mandatory=$true)][string]$Repositorio,
    [Parameter(Mandatory=$true)][string]$DiretorioBackup,
    [switch]$Inspecionar,
    [switch]$ConterFalha
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'seguranca-etapa14.ps1')
$principal = [Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent())
if (!$principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    throw 'Abra Windows PowerShell 5.1 como administrador e execute com -WhatIf primeiro.'
}
if ($PSVersionTable.PSEdition -ne 'Desktop' -or $PSVersionTable.PSVersion.Major -ne 5) {
    throw 'Utilize Windows PowerShell 5.1.'
}
$raiz = Join-Path $env:ProgramData 'Magika\IntegracaoEtapa14'
$pai = Split-Path -Parent $raiz
$nomes = @('magika_autoridade14','magika_executor14')
Test-CaminhoAdministrativoEtapa14 -Caminho $raiz -PermitirAusente
if ($Inspecionar -and $ConterFalha) { throw 'Escolha inspeção ou contenção.' }
if ($Inspecionar -or $ConterFalha) {
    foreach ($nome in $nomes) {
        Get-LocalUser -Name $nome -ErrorAction SilentlyContinue | Select-Object Name,SID,Enabled
    }
    foreach ($pasta in @($pai,$raiz)) {
        if (Test-Path -LiteralPath $pasta) { Get-Acl -LiteralPath $pasta | Select-Object Path,Owner,Sddl }
    }
    $registro = Join-Path $raiz 'preparacao.txt'
    $linhasRegistro = @()
    if (Test-Path -LiteralPath $registro) {
        if ((Get-Item -LiteralPath $registro -Force -ErrorAction Stop).Attributes -band [IO.FileAttributes]::ReparsePoint) {
            throw 'Registro de preparação redirecionado.'
        }
        $aclRegistro = Get-Acl -LiteralPath $registro
        $tipoSid = [Security.Principal.SecurityIdentifier]
        $administrativos = @('S-1-5-18','S-1-5-32-544')
        if ($aclRegistro.GetOwner($tipoSid).Value -notin $administrativos -or
            @($aclRegistro.GetAccessRules($true,$true,$tipoSid) | Where-Object {
                $_.AccessControlType -eq 'Allow' -and $_.IdentityReference.Value -notin $administrativos
            }).Count) { throw 'Registro de preparação fora da administração.' }
        $linhasRegistro = @(Get-Content -LiteralPath $registro -Encoding UTF8)
        $linhasRegistro
    }
    if ($ConterFalha) {
        if (!$linhasRegistro.Count) { throw 'Sem registro administrativo; nenhum recurso será adotado.' }
        foreach ($linha in $linhasRegistro) {
            if ($linha -notmatch '^(magika_(?:autoridade|executor)14)\|(S-1-5-21-(?:\d+-){3}\d+)\|criada desabilitada$') { continue }
            $conta = Get-LocalUser -Name $Matches[1] -ErrorAction SilentlyContinue
            if ($conta -and $conta.SID.Value -eq $Matches[2] -and $conta.Enabled -and
                $PSCmdlet.ShouldProcess($conta.Name,'Desabilitar a conta registrada sem excluir recursos')) {
                $conta | Disable-LocalUser
                "Contenção manual: $($conta.Name)|$($conta.SID.Value)" | Add-Content -LiteralPath $registro -Encoding UTF8
            }
        }
    }
    return
}
if (Test-Path -LiteralPath $raiz) { throw 'Árvore existente preservada. Inspecione seu estado antes de continuar.' }
$administradores = [Security.Principal.SecurityIdentifier]::new('S-1-5-32-544')
$sistema = [Security.Principal.SecurityIdentifier]::new('S-1-5-18')
$daclPrivada = [Security.AccessControl.DirectorySecurity]::new()
$daclPrivada.SetOwner($administradores)
$daclPrivada.SetAccessRuleProtection($true,$false)
foreach ($sid in @($administradores,$sistema)) {
    $regra = [Security.AccessControl.FileSystemAccessRule]::new($sid,'FullControl',
        'ContainerInherit,ObjectInherit','None','Allow')
    $daclPrivada.AddAccessRule($regra)
}
foreach ($caminho in @($env:ProgramData,$pai)) {
    if ((Test-Path -LiteralPath $caminho) -and
        ((Get-Item -LiteralPath $caminho -Force -ErrorAction Stop).Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        throw 'Caminho administrativo redirecionado.'
    }
}
if (Test-Path -LiteralPath $pai) {
    $aclPai = Get-Acl -LiteralPath $pai
    $principais = @($administradores.Value,$sistema.Value)
    $mutaveis = @($aclPai.GetAccessRules($true,$true,[Security.Principal.SecurityIdentifier]) |
        Where-Object {
            $_.AccessControlType -eq 'Allow' -and $_.IdentityReference.Value -notin $principais -and
            ($_.FileSystemRights -band [Security.AccessControl.FileSystemRights]::DeleteSubdirectoriesAndFiles)
        })
    if ($mutaveis.Count -or $aclPai.GetOwner([Security.Principal.SecurityIdentifier]).Value -notin $principais) {
        throw 'A pasta pai existente permite controle fora da administração.'
    }
}
$origem = (Get-Item -LiteralPath $Repositorio).FullName
$backup = (Get-Item -LiteralPath $DiretorioBackup).FullName
$backupAcl = Join-Path $backup ('magika-etapa14-acl-'+(Get-Date -Format 'yyyyMMdd-HHmmss')+'.txt')
$arquivos = @('src','node_modules','package.json','package-lock.json')
$sonda = Join-Path $PSScriptRoot 'testar-identidade-etapa14.ps1'
$hashSonda = (Get-FileHash -LiteralPath $sonda -Algorithm SHA256).Hash
foreach ($nome in $nomes) {
    if (Get-LocalUser -Name $nome -ErrorAction SilentlyContinue) {
        throw "Identidade existente preservada: $nome."
    }
}
$inventarioOrigem = @(Get-InventarioCodigoEtapa14 -Raiz $origem | Sort-Object Caminho)

if (!$PSCmdlet.ShouldProcess($raiz,'Criar as identidades e a árvore local dedicada após revisar a prévia')) { return }
if (!(Test-Path -LiteralPath $pai)) { [IO.Directory]::CreateDirectory($pai,$daclPrivada) | Out-Null }
Test-CaminhoAdministrativoEtapa14 -Caminho $raiz -PermitirAusente
if (Test-Path -LiteralPath $raiz) { throw 'A raiz apareceu durante a preparação. Nenhum recurso será adotado.' }
[IO.Directory]::CreateDirectory($raiz,$daclPrivada) | Out-Null
Test-CaminhoAdministrativoEtapa14 -Caminho $raiz
$registro = Join-Path $raiz 'preparacao.txt'
'Raiz criada; aplicação em andamento.' | Set-Content -LiteralPath $registro -Encoding UTF8
& "$env:SystemRoot\System32\icacls.exe" $registro /setowner '*S-1-5-32-544'
if ($LASTEXITCODE) { throw 'Proprietário administrativo do registro não foi aplicado.' }
$contas = foreach ($nome in $nomes) {
    $segredo = Read-Host "Senha exclusiva para $nome" -AsSecureString
    try {
        $conta = New-LocalUser -Name $nome -Password $segredo -Description 'Magika etapa 14, conta local dedicada' -Disabled
        "$($conta.Name)|$($conta.SID.Value)|criada desabilitada" | Add-Content -LiteralPath $registro -Encoding UTF8
        foreach ($grupo in Get-LocalGroup) {
            if ($grupo.SID.Value -eq 'S-1-5-32-544' -or $grupo.Name -eq 'docker-users') {
                if (Get-LocalGroupMember -SID $grupo.SID | Where-Object SID -EQ $conta.SID) {
                    throw "Identidade dedicada aparece em grupo proibido: $nome."
                }
            }
        }
        $conta
    } finally {
        $segredo.Dispose()
    }
}
$codigo = Join-Path $raiz 'codigo'
foreach ($relativo in @('codigo','autoridade','executor','autoridade\config','autoridade\logs',
    'autoridade\temp','executor\logs','executor\journal','executor\temp')) {
    New-Item -ItemType Directory -Path (Join-Path $raiz $relativo) -Force | Out-Null
}
& "$env:SystemRoot\System32\icacls.exe" $raiz /setowner '*S-1-5-32-544' /T
if ($LASTEXITCODE) { throw 'Proprietário administrativo não foi aplicado.' }
$scriptAcl = Join-Path $PSScriptRoot 'acls-etapa14.ps1'
$parametros = @{Acao='Aplicar'; Raiz=$raiz; Backup=$backupAcl;
    AutoridadeSid=$contas[0].SID.Value; ExecutorSid=$contas[1].SID.Value}
& $scriptAcl @parametros -WhatIf
& $scriptAcl @parametros -Confirm
"Backup DACL esperado: $backupAcl" | Add-Content -LiteralPath $registro -Encoding UTF8
Test-CaminhoAdministrativoEtapa14 -Caminho $codigo
$aclCodigo = Get-Acl -LiteralPath $codigo
$principaisCodigo = @($administradores.Value,$sistema.Value,$contas[0].SID.Value,$contas[1].SID.Value)
$maskEscrita = 0x40000000 -bor 0x10000000 -bor 0x000D0156
foreach ($regra in $aclCodigo.GetAccessRules($true,$true,[Security.Principal.SecurityIdentifier])) {
    if ($regra.AccessControlType -eq 'Allow' -and $regra.IdentityReference.Value -notin @($administradores.Value,$sistema.Value) -and
        ($regra.IdentityReference.Value -notin $principaisCodigo -or ([int]$regra.FileSystemRights -band $maskEscrita))) {
        throw 'Código compartilhado permite acesso indevido ou mutação por uma identidade dedicada.'
    }
}
if (!$aclCodigo.AreAccessRulesProtected -or !(Test-Path -LiteralPath $backupAcl)) {
    throw 'ACL do código ou backup não confirmado. As contas permanecem desabilitadas.'
}
foreach ($pareamento in @( @{ Pasta='autoridade'; Sid=$contas[0].SID.Value },
    @{ Pasta='executor'; Sid=$contas[1].SID.Value } )) {
    $acl = Get-Acl -LiteralPath (Join-Path $raiz $pareamento.Pasta)
    $permitidas = @($acl.GetAccessRules($true,$true,[Security.Principal.SecurityIdentifier]) |
        Where-Object { $_.AccessControlType -eq 'Allow' } | ForEach-Object { $_.IdentityReference.Value })
    if (!$acl.AreAccessRulesProtected -or $pareamento.Sid -notin $permitidas -or
        @($permitidas | Where-Object { $_ -notin @($administradores.Value,$sistema.Value,$pareamento.Sid) }).Count) {
        throw 'DACL privada não confirmada. A cópia de código permanece suspensa.'
    }
}
foreach ($arquivo in $arquivos) {
    Copy-Item -LiteralPath (Join-Path $origem $arquivo) -Destination $codigo -Recurse
}
Copy-Item -LiteralPath $sonda -Destination $codigo
if ((Get-FileHash -LiteralPath (Join-Path $codigo 'testar-identidade-etapa14.ps1') -Algorithm SHA256).Hash -ne $hashSonda) {
    throw 'A sonda compartilhada diverge da origem.'
}
& "$env:SystemRoot\System32\icacls.exe" $codigo /setowner '*S-1-5-32-544' /T
if ($LASTEXITCODE) { throw 'Proprietário administrativo do código não foi aplicado.' }
$inventarioDestino = @(Get-InventarioCodigoEtapa14 -Raiz $codigo -ExigirAclHerdada | Sort-Object Caminho)
if (Compare-Object $inventarioOrigem $inventarioDestino -Property Caminho,SHA256) {
    throw 'Integridade do código compartilhado divergente. As contas permanecem desabilitadas.'
}
$inventarioDestino | Export-Csv -LiteralPath (Join-Path $raiz 'codigo-sha256.csv') -NoTypeInformation -Encoding UTF8
& $scriptAcl -Acao Verificar -Raiz $raiz -Backup $backupAcl
$contas | Enable-LocalUser
'Preparação íntegra; contas habilitadas. Testes efetivos ainda pendentes.' | Add-Content -LiteralPath $registro -Encoding UTF8
$contas = Get-LocalUser -Name $nomes
$contas | Select-Object Name,SID,Enabled
Write-Output "Backup da DACL: $backupAcl"
