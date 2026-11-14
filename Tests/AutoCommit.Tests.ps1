#Requires -Version 5.1
#Requires -Module Pester
# _Sync used to ship a second commit engine (Start-AutoCommit) while the live
# path committed inline and the pre-commit hook carried a third copy of the
# staging rules. The helpers below are now the single owners of those rules.

BeforeAll {
    $script:SyncRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
    $null = Import-Module (Join-Path $script:SyncRoot 'gsync.module.psm1') -Force -Global -DisableNameChecking -ErrorAction SilentlyContinue
}

Describe 'AutoCommit staging helpers' {
    It 'does not expose a duplicate commit engine' {
        Get-Command Start-AutoCommit -ErrorAction SilentlyContinue | Should -BeNullOrEmpty -Because 'the live path owns commit message generation and the interactive confirm'
    }

    It 'filters excluded extensions and directories' {
        $cfg = [PSCustomObject]@{
            excludedExtensions  = @('.tmp', '.log')
            excludedDirectories = @('bin', 'obj')
        }
        $staged = @('src/app.ps1', 'notes.tmp', 'bin/tool.dll', 'obj/cache.bin', 'README.md')
        $smart = @(Get-SmartAutoStageChanges -StagedFiles $staged -AutoConfig $cfg)
        $smart | Should -Be @('src/app.ps1', 'README.md')
    }
}
