
[CmdletBinding()]
param(
    [string]$ContainerName = "magika-postgres-auditoria",
    [string]$DatabaseName = "magika_auditoria"
)

$ErrorActionPreference = "Stop"
Set-StrictMode -Version Latest

$dockerCommand = Get-Command docker -ErrorAction Stop
$docker = $dockerCommand.Source

$testDir = $PSScriptRoot
$migrationDir = Join-Path (Split-Path $testDir -Parent) "migrations"

# Confirma que o container esta em execucao.
$containerRunning = & $docker inspect --format '{{.State.Running}}' $ContainerName

if ($LASTEXITCODE -ne 0 -or "$containerRunning".Trim() -ne "true") {
    throw "Container PostgreSQL nao encontrado ou parado: $ContainerName"
}

function Invoke-DockerQuery {
    param([Parameter(Mandatory = $true)][string]$Query)

    $result = & $docker exec $ContainerName psql --no-psqlrc -U postgres -d $DatabaseName -t -A -c $Query
    $exitCode = $LASTEXITCODE

    if ($exitCode -ne 0) {
        throw "Falha na consulta ao banco local: $DatabaseName"
    }

    return ($result -join "`n")
}

function Invoke-PsqlFile {
    param([Parameter(Mandatory = $true)][string]$FilePath)

    if (-not (Test-Path -LiteralPath $FilePath)) {
        throw "Arquivo SQL nao encontrado: $FilePath"
    }

    $fileName = [System.IO.Path]::GetFileName($FilePath)
    $containerFile = "/tmp/magika-regression-$fileName"

    Write-Host ""
    Write-Host "Copiando: $fileName"

    & $docker cp $FilePath "${ContainerName}:$containerFile"

    if ($LASTEXITCODE -ne 0) {
        throw "Falha ao copiar arquivo SQL: $fileName"
    }

    try {
        Write-Host "Executando: $fileName"

        & $docker exec $ContainerName psql --no-psqlrc -v ON_ERROR_STOP=1 -U postgres -d $DatabaseName -f $containerFile

        $exitCode = $LASTEXITCODE

        if ($exitCode -ne 0) {
            throw "psql retornou codigo $exitCode ao executar $fileName"
        }
    }
    finally {
        & $docker exec $ContainerName rm -f $containerFile | Out-Null
    }
}

# Validacao da versao.
$versionText = Invoke-DockerQuery "SHOW server_version_num;"
$version = [int]$versionText.Trim()

if ($version -lt 170000) {
    throw "PostgreSQL 17 ou superior necessario. Versao detectada: $version"
}

Write-Host "PostgreSQL validado: $version"

# Protecao contra execucao em banco preenchido.
$publicObjects = Invoke-DockerQuery "SELECT count(*) FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace WHERE n.nspname = 'public' AND c.relkind IN ('r','p','v','m');"

if ([int]$publicObjects.Trim() -ne 0) {
    throw "O schema public nao esta vazio. Nenhum objeto sera apagado ou sobrescrito."
}

Write-Host "Banco local vazio confirmado."
Write-Host "Container: $ContainerName"
Write-Host "Banco: $DatabaseName"
Write-Host "Execucao restrita ao PostgreSQL local."

# Schema e preparacao do cenario legado.
Invoke-PsqlFile (Join-Path $testDir "schema_base_supabase.sql")
Invoke-PsqlFile (Join-Path $testDir "patch_indices_17211011.sql")
Invoke-PsqlFile (Join-Path $testDir "seed_legacy_grupo.sql")

# Migrations e verificacao do backfill.
Invoke-PsqlFile (Join-Path $migrationDir "20261117220000_criacao_grupo_whatsapp_por_turma.sql")
Invoke-PsqlFile (Join-Path $testDir "assert_legacy_group_backfill.sql")
Invoke-PsqlFile (Join-Path $migrationDir "20261117235959_concessoes_confirmacao_reconciliacao_v2.sql")

Invoke-PsqlFile (Join-Path $migrationDir "20261118210000_concessoes_integradas_confirmacao_presenca.sql")
Invoke-PsqlFile (Join-Path $migrationDir "20261120120000_idempotencia_inicio_criacao_grupo.sql")
Invoke-PsqlFile (Join-Path $migrationDir "20261120121000_criacao_grupo_multiplos_participantes.sql")

Invoke-PsqlFile (Join-Path $migrationDir "20261126120000_restringe_renovacao_grupo_contratado.sql")

Invoke-PsqlFile (Join-Path $migrationDir "20261126121000_restringe_exposicao_lease_criacao_grupo.sql")

Invoke-PsqlFile (Join-Path $migrationDir "20261126122000_encadeia_periodos_renovacao.sql")

Invoke-PsqlFile (Join-Path $migrationDir "20261126123000_consolida_regras_renovacao.sql")

Invoke-PsqlFile (Join-Path $migrationDir "20261126124000_unifica_elegibilidade_operacional.sql")

Invoke-PsqlFile (Join-Path $migrationDir "20261126125000_autoriza_mutacoes_e_compensacao.sql")
Invoke-PsqlFile (Join-Path $migrationDir "20261126126000_correlacao_hibrida_criacao.sql")
Invoke-PsqlFile (Join-Path $migrationDir "20261126127000_protege_jid_insercao_criacao.sql")
Invoke-PsqlFile (Join-Path $migrationDir "20261126128000_restringe_reinsercao_vigencia_efetiva.sql")
Invoke-PsqlFile (Join-Path $testDir "bootstrap_auth_integracao_local.sql")
Invoke-PsqlFile (Join-Path $migrationDir "20261126129000_isola_integracao_autorizacao_por_execucao.sql")
Invoke-PsqlFile (Join-Path $testDir "autorizacao_integracao_local.sql")
Invoke-PsqlFile (Join-Path $migrationDir "20261127051203_identifica_escopo_fixtures_integracao.sql")
Invoke-PsqlFile (Join-Path $testDir "escopo_fixtures_integracao.sql")
Invoke-PsqlFile (Join-Path $migrationDir "20261127052414_aplica_escopo_triggers_pagamento.sql")
Invoke-PsqlFile (Join-Path $migrationDir "20261127052632_protege_consumidores_notificacoes_operacionais.sql")
Invoke-PsqlFile (Join-Path $migrationDir "20261127053107_restringe_reivindicacao_remocao_por_execucao.sql")
Invoke-PsqlFile (Join-Path $migrationDir "20261127053349_protege_reivindicacoes_inclusao_operacionais.sql")
Invoke-PsqlFile (Join-Path $migrationDir "20261127054234_isola_reservas_criacao_por_execucao.sql")
Invoke-PsqlFile (Join-Path $migrationDir "20261127054515_isola_reivindicacao_inclusao_autenticada.sql")
Invoke-PsqlFile (Join-Path $migrationDir "20261127055309_protege_marcadores_e_transicoes_integracao.sql")
Invoke-PsqlFile (Join-Path $migrationDir "20261127055544_confirma_remocao_por_escopo_e_identidade.sql")
Invoke-PsqlFile (Join-Path $migrationDir "20261127060500_isola_registro_jid_criacao.sql")
Invoke-PsqlFile (Join-Path $migrationDir "20261127060635_confirma_criacao_individual_por_escopo.sql")
Invoke-PsqlFile (Join-Path $migrationDir "20261127060808_confirma_inclusao_e_criacao_multipla_por_escopo.sql")
Invoke-PsqlFile (Join-Path $migrationDir "20261127061031_isola_finalizacoes_whatsapp.sql")
Invoke-PsqlFile (Join-Path $migrationDir "20261127061152_restringe_recuperacao_e_reconciliacao_operacionais.sql")
Invoke-PsqlFile (Join-Path $migrationDir "20261127061312_integra_compensacao_e_notificacoes.sql")
Invoke-PsqlFile (Join-Path $migrationDir "20261127062053_prova_privada_recuperacao_criacao.sql")
Invoke-PsqlFile (Join-Path $migrationDir "20261127063143_delega_autoridade_simulacao_whatsapp.sql")
Invoke-PsqlFile (Join-Path $migrationDir "20261127231200_reconcilia_remocao_simulada.sql")
Invoke-PsqlFile (Join-Path $migrationDir "20261127234500_reconcilia_inclusao_simulada.sql")
Invoke-PsqlFile (Join-Path $migrationDir "20261127234600_reconcilia_criacao_simulada.sql")
Invoke-PsqlFile (Join-Path $migrationDir "20261127234700_verifica_identidade_pn_lid_simulada.sql")
Invoke-PsqlFile (Join-Path $migrationDir "20261128002200_autoriza_identidade_transporte_simulado.sql")
Invoke-PsqlFile (Join-Path $migrationDir "20261128010000_vincula_identidade_a_reconciliacao.sql")
Invoke-PsqlFile (Join-Path $migrationDir "20261128010500_ciclo_fixtures_integracao.sql")
Invoke-PsqlFile (Join-Path $testDir "reivindicacao_remocao_integracao.sql")
Invoke-PsqlFile (Join-Path $testDir "escopo_pagamentos_integracao.sql")
Invoke-PsqlFile (Join-Path $testDir "reservas_criacao_integracao.sql")

# Testes funcionais.
Invoke-PsqlFile (Join-Path $testDir "criacao_grupo_whatsapp.sql")
Invoke-PsqlFile (Join-Path $testDir "concessoes_grupos_whatsapp.sql")
Invoke-PsqlFile (Join-Path $testDir "fixtures_concorrencia_local.sql")
Invoke-PsqlFile (Join-Path $testDir "elegibilidade_operacional.sql")
Invoke-PsqlFile (Join-Path $testDir "expiracao_lease_local.sql")
Invoke-PsqlFile (Join-Path $testDir "reentrada_token_criacao_grupo_local.sql")
Invoke-PsqlFile (Join-Path $testDir "criacao_multipla_local.sql")
Invoke-PsqlFile (Join-Path $testDir "correlacao_hibrida_criacao.sql")
Invoke-PsqlFile (Join-Path $testDir "renovacoes_sobreposicao_fixture.sql")
Invoke-PsqlFile (Join-Path $testDir "renovacoes_sobreposicao.sql")
Invoke-PsqlFile (Join-Path $testDir "renovacoes_consolidadas.sql")
Invoke-PsqlFile (Join-Path $testDir "autorizacao_compensacao_whatsapp.sql")
Invoke-PsqlFile (Join-Path $testDir "reinsercao_vigencia_efetiva.sql")
Invoke-PsqlFile (Join-Path $testDir "cleanup_legacy_grupo.sql")

Write-Host ""
Write-Host "SUCESSO: todas as etapas da regressao SQL foram executadas."
