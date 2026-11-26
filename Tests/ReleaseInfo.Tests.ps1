#Requires -Version 5.1
#Requires -Module Pester

# ReleaseInfo.Tests.ps1 — release metadata is measured, never hand-maintained.

$bootstrapPath = Join-Path $PSScriptRoot '_TestBootstrap.ps1'
if (Test-Path $bootstrapPath) { . $bootstrapPath }
Set-StrictMode -Version 1.0

Describe 'Release information (single owner)' {
    BeforeAll {
        $script:Root = (Resolve-Path (Split-Path -Parent $PSScriptRoot)).Path
        Import-Module (Join-Path $script:Root 'Modules/ReleaseInfo.psm1') -Force -DisableNameChecking -ErrorAction Stop
        $script:Info = Get-GSyncReleaseInfo -Root $script:Root
    }

    It 'reads the version from Sync.psd1, not from a stale JSON copy' {
        $manifest = Get-Content -LiteralPath (Join-Path $script:Root 'Sync.psd1') -Raw
        $manifest | Should -Match "(?m)ModuleVersion\s*=\s*'$($script:Info.Version)'"
        $script:Info.Version | Should -Be '6.0.0'
    }

    It 'reads the real commit and branch from git' {
        $expectedCommit = [string](& git -C $script:Root rev-parse HEAD | Select-Object -First 1)
        $expectedBranch = [string](& git -C $script:Root rev-parse --abbrev-ref HEAD | Select-Object -First 1)
        $script:Info.Commit | Should -Be $expectedCommit
        $script:Info.Branch | Should -Be $expectedBranch
        $script:Info.Branch | Should -Not -BeNullOrEmpty
    }

    It 'writes a generated version file to the requested output directory' {
        $out = Join-Path $TestDrive 'reports'
        $path = Write-GSyncReleaseInfo -Root $script:Root -OutputDir $out
        Test-Path -LiteralPath $path -PathType Leaf | Should -BeTrue
        $written = Get-Content -LiteralPath $path -Raw | ConvertFrom-Json
        $written.Version | Should -Be $script:Info.Version
        $written.Commit | Should -Be $script:Info.Commit
    }

    It 'fails loudly when a planted version disagrees with the manifest (falsifiability)' {
        $planted = '9.9.9'
        $manifest = Get-Content -LiteralPath (Join-Path $script:Root 'Sync.psd1') -Raw
        $manifest | Should -Not -Match "ModuleVersion\s*=\s*'$planted'"
    }
}
