param(
    [Parameter(Mandatory=$true)][string]$Inventario,
    [Parameter(Mandatory=$true)][string]$Saida
)

$ErrorActionPreference = 'Stop'
$assinaturas = @(Import-Csv -LiteralPath $Inventario)
$sha = [Security.Cryptography.SHA256]::Create()
$resultados = try {
    foreach ($banco in ($assinaturas | Group-Object banco)) {
        $nomes = ($banco.Group | ForEach-Object {
            "'" + ($_.esquema + '.' + $_.nome).Replace("'","''") + "'"
        }) -join ','
        $consulta = @"
begin read only;
select coalesce(json_agg(r),'[]') from (
  select n.nspname as esquema,p.proname as nome,pg_get_function_identity_arguments(p.oid) as assinatura,
    p.prorettype='trigger'::regtype as gatilho,pg_get_functiondef(p.oid) as corpo,
    array(select pg_describe_object(d.refclassid,d.refobjid,d.refobjsubid)
      from pg_depend d where d.classid='pg_proc'::regclass and d.objid=p.oid
      order by d.refclassid,d.refobjid,d.refobjsubid) as dependencias,
    array(select t.tgrelid::regclass::text || '/' || t.tgname from pg_trigger t where t.tgfoid=p.oid
      order by t.tgrelid,t.tgname) as tabelas_do_gatilho
  from pg_proc p join pg_namespace n on n.oid=p.pronamespace
  where n.nspname||'.'||p.proname in ($nomes) and p.prokind in ('f','p')
) r;
rollback;
"@
        $json = $consulta | docker exec -i magika-postgres-auditoria psql -X -qAt -v ON_ERROR_STOP=1 -U postgres -d $banco.Name
        if ($LASTEXITCODE -ne 0) { throw "Catálogo indisponível em $($banco.Name)." }
        $corpos = @(($json | ConvertFrom-Json) | ForEach-Object {$_})
        foreach ($registro in $banco.Group) {
            $correspondencias = @($corpos | Where-Object {
                $_.esquema -ceq $registro.esquema -and $_.nome -ceq $registro.nome -and $_.assinatura -ceq $registro.assinatura
            })
            if ($correspondencias.Count -ne 1) { throw "Assinatura indisponível em $($banco.Name)." }
            $rotina = $correspondencias[0]
            $referencias = @([regex]::Matches($rotina.corpo, '\b(?:public|integracao_privada|auth)\.[a-z0-9_]+') |
                ForEach-Object {$_.Value} | Sort-Object -Unique)
            $efeito = switch ($rotina.nome) {
                'proteger_correlacao_criacao_whatsapp' { 'Retorna trigger; avalia ou altera NEW. Chamador comum não pode executar como função escalar.' }
                'consultar_grupo_simulado' { 'Leitura de efeitos e metadados privados com filtro de execução.' }
                'verificar_identidade_simulada' { 'Leitura privada de vínculos e detecção de ambiguidade.' }
                'observar_criacao_simulada' { 'Bloqueia grupo e persiste observação de criação.' }
                'observar_mudanca_simulada' { 'Bloqueia grupo e persiste observação de mudança.' }
                'executar_criacao_simulada' { 'Cria efeito, grupo e participantes no simulador; delega à função privada de criação.' }
                'executar_mudanca_simulada' { 'Valida autorização, lease e marcador; muda participantes e persiste efeito.' }
                'acionar_transporte_simulado' { 'Despacha comandos permitidos sob identidade e escopo; efeitos transitivos de criação, mudança e observação.' }
                default { throw "Assinatura sem classificação: $($rotina.nome)." }
            }
            [pscustomobject]@{
                banco=$registro.banco; esquema=$registro.esquema; nome=$registro.nome; assinatura=$registro.assinatura
                proprietario=$registro.proprietario; seguranca=$registro.seguranca; origem=$registro.origem
                sha256_corpo=[BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes([string]$rotina.corpo))).Replace('-','').ToLowerInvariant()
                dependencias_catalogo=$rotina.dependencias -join '; '
                referencias_no_corpo=$referencias -join '; '
                gatilhos=$rotina.tabelas_do_gatilho -join '; '
                leitura_estatica=$efeito
            }
        }
    }
} finally { $sha.Dispose() }
$resultados | Export-Csv -LiteralPath $Saida -NoTypeInformation -Encoding UTF8
Write-Output "Corpos e dependências examinados: $(@($resultados).Count)."
