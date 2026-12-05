#Requires -Version 5.1
#Requires -Module Pester

$bootstrapPath = Join-Path $PSScriptRoot '_TestBootstrap.ps1'
if (Test-Path $bootstrapPath) { . $bootstrapPath }
Set-StrictMode -Version 1.0

Describe 'Sync pipeline phases' {
    BeforeAll {
        $script:Root = (Resolve-Path (Split-Path -Parent $PSScriptRoot)).Path
        Import-Module (Join-Path $script:Root 'Core/SyncPipeline.psm1') -Force -DisableNameChecking -ErrorAction Stop
    }

    BeforeEach { Clear-SyncPipelineHandlers }

    It 'registers and runs a handler for a phase' {
        $script:ran = $false
        Register-SyncPipelineHandler -Phase 'pre-commit' -Name 'probe' -Handler { param($Context) $script:ran = $true }
        $results = @(Invoke-SyncPipelinePhase -Phase 'pre-commit' -Context @{ Project = 'x' })
        $results.Count | Should -Be 1
        $results[0].Status | Should -Be 'ok'
        $script:ran | Should -BeTrue
    }

    It 'does not run a handler registered for another phase' {
        $script:ran = $false
        Register-SyncPipelineHandler -Phase 'pre-commit' -Name 'probe' -Handler { param($Context) $script:ran = $true }
        @(Invoke-SyncPipelinePhase -Phase 'post-commit' -Context @{}).Count | Should -Be 0
        $script:ran | Should -BeFalse
    }

    It 'reports a handler error without throwing' {
        Register-SyncPipelineHandler -Phase 'pre-push' -Name 'bad' -Handler { throw 'boom' }
        $results = @(Invoke-SyncPipelinePhase -Phase 'pre-push' -Context @{})
        $results[0].Status | Should -Be 'error'
        $results[0].Message | Should -Match 'boom'
    }

    It 'returns an empty result set when no handler is registered' {
        @(Invoke-SyncPipelinePhase -Phase 'post-push' -Context @{}).Count | Should -Be 0
    }
}