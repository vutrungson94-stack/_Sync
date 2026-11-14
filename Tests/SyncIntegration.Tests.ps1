#Requires -Version 5.1
#Requires -Module Pester
# End-to-end sync is covered by LiveCapability.Tests.ps1. This file pins the
# module boundary: the shipped entry points must be importable without a repo,
# and the public surface must not disappear.

BeforeAll {
    $script:SyncRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
    $null = Import-Module (Join-Path $script:SyncRoot 'gsync.module.psm1') -Force -Global -DisableNameChecking -ErrorAction SilentlyContinue
}

Describe 'Sync module integration surface' {
    It 'exports the live path entry points' {
        foreach ($name in @('Start-GSync', 'Invoke-GSyncFailureRecovery', 'Invoke-EnabledSyncPlugins')) {
            Get-Command $name -ErrorAction SilentlyContinue | Should -Not -BeNullOrEmpty -Because "$name is part of the module contract"
        }
    }

    It 'loads the core snapshot primitives' {
        Get-Command New-SyncSnapshot -ErrorAction SilentlyContinue | Should -Not -BeNullOrEmpty
        Get-Command Restore-SyncSnapshot -ErrorAction SilentlyContinue | Should -Not -BeNullOrEmpty
    }
}
