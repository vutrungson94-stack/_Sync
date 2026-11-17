#Requires -Version 5.1
#Requires -Module Pester

$bootstrapPath = Join-Path $PSScriptRoot '_TestBootstrap.ps1'
if (Test-Path $bootstrapPath) { . $bootstrapPath }
Set-StrictMode -Version 1.0

Describe 'MultiRepo' {
    BeforeAll {
        $mod = Join-Path (Split-Path $PSScriptRoot -Parent) 'Modules/MultiRepo.psm1'
        if (Test-Path $mod) {
            Import-Module $mod -Force -DisableNameChecking -ErrorAction Stop
        }
    }

    It 'exports Start-MultiRepoSync' {
        Get-Command Start-MultiRepoSync -ErrorAction SilentlyContinue | Should -Not -BeNullOrEmpty
    }

    It 'exports Get-SyncRepoList' {
        Get-Command Get-SyncRepoList -ErrorAction SilentlyContinue | Should -Not -BeNullOrEmpty
    }

    It 'Get-SyncRepoList returns empty when no repos' {
        $repos = Get-SyncRepoList -RootRepoPath (New-TemporaryFile)
        $repos | Should -BeNullOrEmpty
    }
}
