param([Parameter(Mandatory=$true)][string]$Diretorio)

$ErrorActionPreference = 'Stop'
$container = 'magika-postgres-auditoria'

function Invoke-Catalogo([string]$Banco, [string]$Consulta) {
    $resultado = "begin read only;`n$Consulta`nrollback;" |
        docker exec -i $container psql -X -qAt -v ON_ERROR_STOP=1 -U postgres -d $Banco
    if ($LASTEXITCODE -ne 0) { throw "Falha de leitura do catálogo de $Banco." }
    return $resultado
}

$bancos = @((Invoke-Catalogo postgres @'
select coalesce(json_agg(datname order by datname),'[]')
from pg_database where datallowconn and has_database_privilege('magika_simulador',oid,'CONNECT');
'@ | ConvertFrom-Json) | ForEach-Object {$_})
$registros = foreach ($banco in $bancos) {
    (Invoke-Catalogo $banco @'
select coalesce(json_agg(r order by r.esquema,r.assinatura),'[]') from (
  select current_database() as banco, n.nspname as esquema, p.proname as nome,
    pg_get_function_identity_arguments(p.oid) as assinatura, pg_get_userbyid(p.proowner) as proprietario,
    case when p.prosecdef then 'DEFINER' else 'INVOKER' end as seguranca,
    l.lanname as linguagem, p.provolatile as volatilidade,
    array(select distinct case when a.grantee=0 then 'PUBLIC' else pg_get_userbyid(a.grantee) end
      from aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) a
      where a.privilege_type='EXECUTE' and case when a.grantee=0 then true
        else pg_has_role('magika_simulador',a.grantee,'USAGE') end) as origem,
    case when p.prosecdef then 'Possível acesso indireto com direitos do proprietário'
      else 'Direitos do invocador; verificar chamadas transitivas' end as acesso_indireto,
    case when p.provolatile='v' or p.prokind='p' then 'Possível; requer revisão estática'
      else 'Volatilidade declarada restringe escrita SQL direta; revisar dependências e código nativo' end as mutacao
  from pg_proc p join pg_namespace n on n.oid=p.pronamespace join pg_language l on l.oid=p.prolang
  where n.nspname not in ('pg_catalog','information_schema')
    and has_schema_privilege('magika_simulador',n.oid,'USAGE')
    and has_function_privilege('magika_simulador',p.oid,'EXECUTE')
) r;
'@ | ConvertFrom-Json) | ForEach-Object {$_}
}
@($registros) | Select-Object banco,esquema,nome,assinatura,proprietario,seguranca,linguagem,volatilidade,
    @{Name='origem';Expression={$_.origem -join ','}},acesso_indireto,mutacao |
    Export-Csv -Encoding UTF8 -NoTypeInformation -LiteralPath (Join-Path $Diretorio 'rotinas-nominais.csv')
Invoke-Catalogo postgres @'
select jsonb_build_object('hba', (select json_agg(h order by rule_number) from (
  select rule_number,type,database,user_name,address,netmask,auth_method,error from pg_hba_file_rules
) h), 'memberships', (select coalesce(json_agg(m),'[]') from (
  select pg_get_userbyid(roleid) as papel, pg_get_userbyid(member) as membro,
    inherit_option,set_option,admin_option from pg_auth_members
    where roleid='magika_simulador'::regrole or member='magika_simulador'::regrole
) m));
'@ | Set-Content -Encoding UTF8 -LiteralPath (Join-Path $Diretorio 'hba-memberships.json')
Write-Output ("Bancos com CONNECT por ACL: {0}; rotinas: {1}; bancos com rotinas: {2}" -f
    $bancos.Count,@($registros).Count,@($registros | Group-Object banco).Count)
