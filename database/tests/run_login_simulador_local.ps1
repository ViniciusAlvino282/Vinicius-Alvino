$ErrorActionPreference = 'Stop'
$container = 'magika-postgres-auditoria'
$banco = 'magika_adaptador_b178e92c'
$login = 'magika_login_auditoria_' + [guid]::NewGuid().ToString('N')
$bytes = New-Object byte[] 32
$rng = [Security.Cryptography.RandomNumberGenerator]::Create()
try { $rng.GetBytes($bytes) } finally { $rng.Dispose() }
$senha = [BitConverter]::ToString($bytes).Replace('-', '').ToLowerInvariant()

function Invoke-AdminSql([string]$Sql) {
    $Sql | docker exec -i $container psql -X -qAt -v ON_ERROR_STOP=1 -U postgres -d $banco
    if ($LASTEXITCODE -ne 0) { throw 'Consulta administrativa local falhou.' }
}

$existente = Invoke-AdminSql "select to_regprocedure('integracao_privada.consultar_grupo_simulado(uuid,text)') is not null;"
if ($existente -ne 't') { throw 'Autoridade delegada ausente no banco sintético.' }

try {
    Invoke-AdminSql @"
begin;
set local password_encryption = 'scram-sha-256';
create role $login login noinherit nosuperuser nocreatedb nocreaterole noreplication nobypassrls password '$senha';
grant magika_simulador to $login with admin false, inherit true, set false;
commit;
"@
    $endereco = docker exec $container hostname -i
    if ($LASTEXITCODE -ne 0 -or $endereco -notmatch '^\d{1,3}(\.\d{1,3}){3}$' -or $endereco -match '^127\.') {
        throw 'Endereço TCP do container inválido.'
    }
    $shell = 'read -r senha && PGPASSWORD=$(printf %s "$senha" | tr -d ''\r'') && export PGPASSWORD && exec psql -X -w -qAt -v ON_ERROR_STOP=1 -h "$1" -U "$2" -d "$3"'
    $consulta = @'
select session_user = current_user
   and not (rolsuper or rolcreatedb or rolcreaterole or rolreplication or rolbypassrls)
   and pg_has_role(current_user, 'magika_simulador', 'USAGE')
   and not pg_has_role(current_user, 'magika_simulador', 'SET')
   and not has_table_privilege(current_user,'integracao_privada.grupos_simulados','SELECT')
   and integracao_privada.consultar_grupo_simulado(
       '00000000-0000-0000-0000-000000000000',
       'mg-int-00000000-0000-0000-0000-000000000000@g.us'
   ) is null
from pg_roles where rolname=current_user;
'@
    $saida = "$senha`n$consulta" | docker exec -i $container sh -c $shell -- $endereco $login $banco
    if ($LASTEXITCODE -ne 0 -or $saida -ne 't') {
        throw "Login ou privilégios delegados incompatíveis (status $LASTEXITCODE, resultado '$saida')."
    }
    $ErrorActionPreference = 'Continue'
    $consultaNegada = "select * from integracao_privada.grupos_simulados"
    $negado = "$senha`n$consultaNegada" | docker exec -i $container sh -c $shell -- $endereco $login $banco 2>&1
    if ($LASTEXITCODE -eq 0 -or ($negado -join ' ') -notmatch 'permission denied') {
        throw 'A leitura direta não foi negada como esperado.'
    }
    $senhaErrada = '0' * 64
    $negado = "$senhaErrada`nselect 1;" | docker exec -i $container sh -c $shell -- $endereco $login $banco 2>&1
    if ($LASTEXITCODE -eq 0 -or ($negado -join ' ') -notmatch 'password authentication failed') {
        throw 'A rota TCP não exigiu a senha esperada.'
    }
    Write-Output 'Login SCRAM delegado aceito. Senha incorreta e leitura direta recusadas.'
} finally {
    $ErrorActionPreference = 'Stop'
    Invoke-AdminSql "drop role if exists $login;"
    $remanescentes = Invoke-AdminSql "select count(*) from pg_roles where rolname='$login';"
    if ($remanescentes -ne '0') { throw 'Login temporário ainda presente.' }
    Write-Output 'Login temporário removido.'
}
