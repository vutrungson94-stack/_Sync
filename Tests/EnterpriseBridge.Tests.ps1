#Requires -Version 5.1
#Requires -Module Pester

# EnterpriseBridge.Tests.ps1 — Enterprise contracts become reachable only when
# an operator opts in; no silent auth gate on a default install.

$bootstrapPath = Join-Path $PSScriptRoot '_TestBootstrap.ps1'
if (Test-Path $bootstrapPath) { . $bootstrapPath }
Set-StrictMode -Version 1.0

Describe 'Enterprise wiring' {
    BeforeAll {
        $script:Root = (Resolve-Path (Split-Path -Parent $PSScriptRoot)).Path
        Import-Module (Join-Path $script:Root 'Enterprise/Enterprise.psm1') -Force -DisableNameChecking -ErrorAction Stop
        Import-Module (Join-Path $script:Root 'Modules/EnterpriseBridge.psm1') -Force -DisableNameChecking -ErrorAction Stop
        $script:AuditPath = Join-Path $TestDrive 'enterprise-audit.jsonl'
        $script:Config = @{
            enterprise = @{
                enabled = $true
                rbac = @{ enabled = $true; role = 'operator' }
                audit = @{ enabled = $true; path = $script:AuditPath }
            }
        }
    }

    It 'is inert on a default install (enterprise disabled)' {
        $disabled = @{ enterprise = @{ enabled = $false } }
        Test-GSyncEnterprisePermission -Config $disabled -Action 'sync:run' | Should -BeTrue
        Write-GSyncEnterpriseAudit -Config $disabled -Actor 'tester' -Action 'sync:run' -Outcome 'success' | Should -BeFalse
    }

    It 'enforces the configured role through the real RBAC contract' {
        Test-GSyncEnterprisePermission -Config $script:Config -Action 'sync:run' -Role 'operator' | Should -BeTrue
        Test-GSyncEnterprisePermission -Config $script:Config -Action 'sync:run' -Role 'viewer' | Should -BeFalse
        Test-GSyncEnterprisePermission -Config $script:Config -Action 'config:read' -Role 'viewer' | Should -BeTrue
    }

    It 'lets GSYNC_ROLE override the config role' {
        $env:GSYNC_ROLE = 'viewer'
        try { Test-GSyncEnterprisePermission -Config $script:Config -Action 'sync:run' | Should -BeFalse }
        finally { Remove-Item Env:GSYNC_ROLE -ErrorAction SilentlyContinue }
    }

    It 'writes an auditable outcome entry with the configured path' {
        $written = Write-GSyncEnterpriseAudit -Config $script:Config -Actor 'tester' -Action 'sync:run' -Outcome 'success' -Metadata @{ correlationId = 'abc' }
        $written | Should -BeTrue
        Test-Path -LiteralPath $script:AuditPath -PathType Leaf | Should -BeTrue
        $trail = @(Get-AuditTrail)
        $trail.Count | Should -BeGreaterOrEqual 1
        $trail[0].actor | Should -Be 'tester'
        Test-AuditIntegrity | Should -BeTrue
    }

    It 'detects a tampered audit entry (falsifiability)' {
        $lines = @(Get-Content -LiteralPath $script:AuditPath)
        $lines[0] = $lines[0] -replace '"outcome":"success"', '"outcome":"denied"'
        Set-Content -LiteralPath $script:AuditPath -Value $lines -Encoding utf8
        Test-AuditIntegrity | Should -BeFalse
    }
}
