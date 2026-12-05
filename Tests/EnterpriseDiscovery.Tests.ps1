#Requires -Version 5.1
#Requires -Module Pester

$bootstrapPath = Join-Path $PSScriptRoot '_TestBootstrap.ps1'
if (Test-Path $bootstrapPath) { . $bootstrapPath }
Set-StrictMode -Version 1.0

Describe 'Enterprise adapter discovery' {
    BeforeAll {
        $script:Root = (Resolve-Path (Split-Path -Parent $PSScriptRoot)).Path
        Import-Module (Join-Path $script:Root 'Enterprise/Enterprise.psm1') -Force -Global -DisableNameChecking -ErrorAction Stop
    }

    It 'discovers every shipped adapter, including licensing and RBAC' {
        $adapters = @(Get-EnterpriseAdapters)
        $adapters.Count | Should -BeGreaterOrEqual 8
        $names = @($adapters | ForEach-Object { $_.Name })
        $names | Should -Contain 'LicensingProvider.psm1'
        $names | Should -Contain 'RbacProvider.psm1'
    }

    It 'imports adapters without throwing' {
        { Import-EnterpriseAdapters } | Should -Not -Throw
    }

    It 'loads optional licensing/RBAC adapters with -IncludeOptional' {
        $script = "Import-Module '$($script:Root)/Enterprise/Enterprise.psm1' -Force -Global -DisableNameChecking -ErrorAction Stop; Import-EnterpriseAdapters -IncludeOptional; if (Get-Command Test-RbacPermission -ErrorAction SilentlyContinue) { 'ok' } else { 'missing' }"
        $out = & pwsh -NoProfile -Command $script
        $out | Should -Be 'ok'
    }
}

Describe 'Multi-repo per-repo extension overrides' {
    BeforeAll {
        $script:Root = (Resolve-Path (Split-Path -Parent $PSScriptRoot)).Path
        $script:Schema = Get-Content -LiteralPath (Join-Path $script:Root 'gsync.config.schema.json') -Raw | ConvertFrom-Json
    }

    It 'declares steps and plugins in repoOverrides' {
        $props = @($script:Schema.properties.multiRepo.properties.repoOverrides.additionalProperties.properties.PSObject.Properties.Name)
        $props | Should -Contain 'steps'
        $props | Should -Contain 'plugins'
    }
}