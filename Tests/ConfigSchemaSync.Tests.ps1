#Requires -Version 5.1
#Requires -Module Pester
# ConfigSchemaSync.Tests.ps1
#
# Falsifiability gate: every `type` value used in gsync.config.json's
# deploy.targets must be declared in the schema's enum. A missing enum
# value causes a runtime config validation failure (e.g. teams/discord
# were added to config but not to the schema enum).
Set-StrictMode -Version 1.0

BeforeAll {
    $script:SyncRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
    $script:ConfigPath = Join-Path $script:SyncRoot 'gsync.config.json'
    $script:SchemaPath = Join-Path $script:SyncRoot 'gsync.config.schema.json'
    $script:Config = Get-Content -LiteralPath $script:ConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json
    $script:Schema = Get-Content -LiteralPath $script:SchemaPath -Raw -Encoding UTF8 | ConvertFrom-Json
}

Describe 'Config schema sync (deploy.targets.type enum)' {

    It 'declares every deploy target type used in config' {
        $enum = @($script:Schema.properties.deploy.properties.targets.items.properties.type.enum)
        $used = @($script:Config.deploy.targets | ForEach-Object { $_.type } | Sort-Object -Unique)
        $missing = @($used | Where-Object { $_ -notin $enum })
        if ($missing.Count -gt 0) { $missing | ForEach-Object { Write-Host "MISSING ENUM: $_" } }
        $missing.Count | Should -Be 0 -Because 'a deploy target type in config must be declared in the schema enum'
    }

    It 'fails loudly on a planted undeclared type (falsifiability)' {
        $enum = @('script', 'http', 'ssh', 'notify', 'smtp', 'slack')
        $used = @('teams')
        $missing = @($used | Where-Object { $_ -notin $enum })
        $missing.Count | Should -BeGreaterThan 0
        ($missing -join ',') | Should -Match 'teams'
    }
}