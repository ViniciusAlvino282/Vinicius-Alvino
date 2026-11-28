function Test-CaminhoAdministrativoEtapa14 {
    param([Parameter(Mandatory=$true)][string]$Caminho,[switch]$PermitirAusente)
    $sidsConfiaveis = @('S-1-5-18','S-1-5-32-544',
        'S-1-5-80-956008885-3418522649-1831038044-1853292631-2271478464')
    $tipoSid = [Security.Principal.SecurityIdentifier]
    $direto = 0x00010000 -bor 0x00040000 -bor 0x00080000 -bor 0x10000000
    $excluirFilhos = 0x40 -bor 0x10000000
    $alvo = [IO.Path]::GetFullPath($Caminho)
    if ($alvo -notmatch '^[A-Za-z]:\\' -or $alvo.Substring(2).Contains(':')) {
        throw 'Use um caminho local absoluto sem fluxo alternativo.'
    }
    $segmentos = @()
    for ($p=$alvo; $p; $p=[IO.Path]::GetDirectoryName($p)) { $segmentos = @($p)+$segmentos }
    foreach ($p in $segmentos) {
        try { $item = Get-Item -LiteralPath $p -Force -ErrorAction Stop }
        catch [Management.Automation.ItemNotFoundException] {
            if ($PermitirAusente) { continue }
            throw "Caminho indisponível: $p"
        }
        if (!$item.PSIsContainer -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            throw "Diretório redirecionado ou inválido: $p"
        }
        $acl = Get-Acl -LiteralPath $p
        if (!$acl.AreAccessRulesCanonical -or $acl.GetOwner($tipoSid).Value -notin $sidsConfiaveis) {
            throw "DACL ou proprietário incompatível: $p"
        }
        $descritor = [Security.AccessControl.RawSecurityDescriptor]::new($acl.Sddl)
        if ($null -eq $descritor.DiscretionaryAcl) { throw "DACL ausente: $p" }
        $mascara = $direto
        if ($p -ne $alvo) { $mascara = $mascara -bor $excluirFilhos }
        foreach ($ace in $acl.GetAccessRules($true,$true,$tipoSid)) {
            if ($ace.AccessControlType -eq 'Allow' -and
                $ace.IdentityReference.Value -notin $sidsConfiaveis -and
                !($ace.PropagationFlags -band [Security.AccessControl.PropagationFlags]::InheritOnly) -and
                ([int]$ace.FileSystemRights -band $mascara)) {
                throw "Direito de excluir ou controlar permissões fora da administração: $p"
            }
        }
    }
}

function Get-InventarioCodigoEtapa14 {
    param([Parameter(Mandatory=$true)][string]$Raiz,[switch]$ExigirAclHerdada)
    $base = (Get-Item -LiteralPath $Raiz -Force -ErrorAction Stop).FullName.TrimEnd('\')
    $pendentes = [Collections.Generic.Stack[string]]::new()
    foreach ($nome in @('src','node_modules','package.json','package-lock.json')) {
        $pendentes.Push((Join-Path $base $nome))
    }
    while ($pendentes.Count) {
        $item = Get-Item -LiteralPath $pendentes.Pop() -Force -ErrorAction Stop
        if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) {
            throw "Ponto de redirecionamento no código: $($item.FullName)"
        }
        if ($ExigirAclHerdada) {
            $acl = Get-Acl -LiteralPath $item.FullName
            $tipoSid = [Security.Principal.SecurityIdentifier]
            if (!$acl.AreAccessRulesCanonical -or $acl.AreAccessRulesProtected -or
                $acl.GetAccessRules($true,$false,$tipoSid).Count -gt 0 -or
                $acl.GetOwner($tipoSid).Value -notin @('S-1-5-18','S-1-5-32-544')) {
                throw "ACL ou proprietário incompatível no código: $($item.FullName)"
            }
        }
        if ($item.PSIsContainer) {
            foreach ($filho in Get-ChildItem -LiteralPath $item.FullName -Force) { $pendentes.Push($filho.FullName) }
        } else {
            [pscustomobject]@{ Caminho=$item.FullName.Substring($base.Length+1);
                SHA256=(Get-FileHash -LiteralPath $item.FullName -Algorithm SHA256).Hash }
        }
    }
}
