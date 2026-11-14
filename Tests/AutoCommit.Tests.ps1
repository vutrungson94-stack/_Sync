#Requires -Version 5.1
#Requires -Module Pester
# AutoCommit exists in the module registry but the live path used to commit
# inline. This test pins the public contract and the disabled-mode guard so
# the module cannot rot silently while nobody calls it.

BeforeAll {
    $script:SyncRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
    $null = Import-Module (Join-Path $script:SyncRoot 'gsync.module.psm1') -Force -Global -DisableNameChecking -ErrorAction SilentlyContinue
}

Describe 'AutoCommit module contract' {
    It 'exports the commit entry point' {
        Get-Command Start-AutoCommit -ErrorAction SilentlyContinue | Should -Not -BeNullOrEmpty
    }

    It 'returns false without touching git when autoCommit is disabled' {
        $cfg = [PSCustomObject]@{ autoCommit = [PSCustomObject]@{ enabled = $false } }
        Start-AutoCommit -Config $cfg -CommitMessage 'test' -RepoRoot $TestDrive | Should -BeFalse
    }
}
