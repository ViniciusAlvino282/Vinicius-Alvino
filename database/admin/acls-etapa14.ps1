[CmdletBinding(SupportsShouldProcess=$true,ConfirmImpact='High')]
param(
    [Parameter(Mandatory=$true)][ValidateSet('Verificar','Aplicar','Restaurar')][string]$Acao,
    [string]$Raiz = 'C:\ProgramData\Magika\IntegracaoEtapa14',
    [Parameter(Mandatory=$true)][string]$Backup,
    [ValidatePattern('^S-1-5-21-(\d+-){3}\d+$')][string]$AutoridadeSid,
    [ValidatePattern('^S-1-5-21-(\d+-){3}\d+$')][string]$ExecutorSid
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'seguranca-etapa14.ps1')
$esperada = Join-Path $env:ProgramData 'Magika\IntegracaoEtapa14'
if ([IO.Path]::GetFullPath($Raiz).TrimEnd('\') -ine $esperada) { throw 'Raiz fora da árvore dedicada.' }
Test-CaminhoAdministrativoEtapa14 -Caminho (Join-Path $Raiz 'codigo')
$base = Get-Item -LiteralPath $Raiz -Force -ErrorAction Stop
$diretorios = @($base.FullName) + @('codigo','autoridade','executor' | ForEach-Object {
    (Get-Item -LiteralPath (Join-Path $base.FullName $_)).FullName
})
foreach ($diretorio in $diretorios) {
    if ((Get-Item -LiteralPath $diretorio).Attributes -band [IO.FileAttributes]::ReparsePoint) {
        throw 'A raiz e os diretórios dedicados devem ser diretórios locais, sem redirecionamento.'
    }
}

function IcaclsSeguro([string[]]$Argumentos) {
    & "$env:SystemRoot\System32\icacls.exe" @Argumentos
    if ($LASTEXITCODE -ne 0) { throw 'Operação de ACL não concluída.' }
}

function Confirmar-EscopoBackupAcl([string]$Arquivo) {
    $linhas = @(Get-Content -LiteralPath $Arquivo -Encoding Unicode | Where-Object { $_ -ne '' })
    if ($linhas.Count -eq 0 -or $linhas.Count % 2) { throw 'Formato de backup DACL inesperado.' }
    for ($i=0; $i -lt $linhas.Count; $i+=2) {
        $caminho = $linhas[$i]
        if ($caminho -notmatch '^IntegracaoEtapa14(?:\\[^\\:]+)*$' -or
            @($caminho.Split('\') | Where-Object { $_ -in @('.','..') -or $_.TrimEnd(' ','.') -ne $_ }).Count) {
            throw 'O backup contém caminho fora da árvore dedicada.'
        }
        $null = [Security.AccessControl.RawSecurityDescriptor]::new($linhas[$i+1])
    }
}

if ($Acao -eq 'Verificar') {
    foreach ($diretorio in $diretorios) {
        IcaclsSeguro @($diretorio,'/verify','/T')
        Get-Acl -LiteralPath $diretorio | Select-Object Path,Owner,Sddl
    }
} elseif ($Acao -eq 'Restaurar') {
    $arquivo = (Get-Item -LiteralPath $Backup).FullName
    Confirmar-EscopoBackupAcl $arquivo
    if ($PSCmdlet.ShouldProcess($base.FullName,'Restaurar DACL do backup aprovado')) {
        IcaclsSeguro @($base.Parent.FullName,'/restore',$arquivo)
    }
} else {
    if (!$AutoridadeSid -or !$ExecutorSid -or $AutoridadeSid -eq $ExecutorSid) { throw 'Informe dois SIDs distintos.' }
    if (Test-Path -LiteralPath $Backup) { throw 'Backup já existe.' }
    $backupAbsoluto = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Backup)
    if ($backupAbsoluto.StartsWith($base.FullName.TrimEnd('\')+'\',[StringComparison]::OrdinalIgnoreCase)) {
        throw 'O backup deve ficar fora da árvore administrada.'
    }
    $sistema = 'S-1-5-18'
    $administradores = 'S-1-5-32-544'
    foreach ($diretorio in $diretorios) {
        $acl = Get-Acl -LiteralPath $diretorio
        if ($acl.GetOwner([Security.Principal.SecurityIdentifier]).Value -notin @($sistema,$administradores)) {
            throw 'O proprietário do diretório deve ser SYSTEM ou Administrators.'
        }
        $explicitas = $acl.GetAccessRules($true,$false,[Security.Principal.SecurityIdentifier])
        if (@($explicitas | Where-Object { $_.IdentityReference.Value -notin @($sistema,$administradores) }).Count) {
            throw 'Prepare uma árvore sem permissões explícitas de contas adicionais.'
        }
    }
    $pendentes = [Collections.Generic.Stack[System.IO.FileSystemInfo]]::new()
    foreach ($filho in Get-ChildItem -LiteralPath $base.FullName -Force) { $pendentes.Push($filho) }
    while ($pendentes.Count) {
        $item = $pendentes.Pop()
        if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Árvore com ponto de redirecionamento.' }
        if ($item.PSIsContainer) {
            foreach ($filho in Get-ChildItem -LiteralPath $item.FullName -Force) { $pendentes.Push($filho) }
        }
        if ($item.FullName -in $diretorios) { continue }
        $acl = Get-Acl -LiteralPath $item.FullName
        if ($acl.AreAccessRulesProtected -or $acl.GetAccessRules($true,$false,[Security.Principal.SecurityIdentifier]).Count -gt 0 -or
            $acl.GetOwner([Security.Principal.SecurityIdentifier]).Value -notin @($sistema,$administradores)) {
            throw 'Os itens internos precisam herdar a DACL, com proprietário administrativo.'
        }
    }
    if ($PSCmdlet.ShouldProcess($base.FullName,'Salvar DACL e aplicar separação às pastas dedicadas')) {
        IcaclsSeguro @($base.FullName,'/save',$backupAbsoluto,'/T')
        Confirmar-EscopoBackupAcl $backupAbsoluto
        $admins = @('*S-1-5-18:(OI)(CI)F','*S-1-5-32-544:(OI)(CI)F')
        $a = "*${AutoridadeSid}"
        $e = "*${ExecutorSid}"
        IcaclsSeguro (@($diretorios[0],'/grant:r')+$admins+@("${a}:RX","${e}:RX",'/inheritance:r'))
        IcaclsSeguro (@($diretorios[1],'/grant:r')+$admins+@("${a}:(OI)(CI)RX","${e}:(OI)(CI)RX",'/inheritance:r'))
        IcaclsSeguro (@($diretorios[2],'/grant:r')+$admins+@("${a}:(OI)(CI)M",'/inheritance:r'))
        IcaclsSeguro (@($diretorios[3],'/grant:r')+$admins+@("${e}:(OI)(CI)M",'/inheritance:r'))
    }
}
