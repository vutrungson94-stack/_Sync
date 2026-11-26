#Requires -Version 5.1
#Requires -Module Pester
# Cleanup.psm1 - the junk-file deleter had 107 uncovered instructions, which
# is precisely the code path that destroys files if it is wrong. The tests
# pin the protected set and the dry-run contract against temp directories.

Set-StrictMode -Version 1.0

BeforeAll {
    $script:Root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
    Import-Module (Join-Path $script:Root 'Modules/Cleanup.psm1') -Force -DisableNameChecking -Scope Global -ErrorAction Stop
}

Describe 'Cleanup patterns and protected paths' {
    It 'never treats *.log as junk' {
        Get-JunkPatterns | Should -Not -Contain '*.log'
    }

    It 'honors config-overridden patterns' {
        Get-CleanupPatterns -Config @{ patterns = @('*.bin', '*.obj') } | Should -Be @('*.bin', '*.obj')
        Get-CleanupPatterns -Config @{ junkCleanup = @{ patterns = @('*.cache') } } | Should -Be @('*.cache')
    }

    It 'protects tool state and repo metadata from deletion' {
        Test-GSyncProtectedPath -Path 'C:\repo\.git\config' | Should -BeTrue
        Test-GSyncProtectedPath -Path 'C:\repo\.gsync.log' | Should -BeTrue
        Test-GSyncProtectedPath -Path 'C:\repo\logs\run.log' | Should -BeTrue
        Test-GSyncProtectedPath -Path 'C:\repo\src\program.ps1' | Should -BeFalse
    }

    It 'resolves protected paths no matter the separator style' {
        Test-GSyncProtectedPath -Path 'C:/repo/.git/config' | Should -BeTrue
        Test-GSyncProtectedPath -Path '/repo/.gsync.log' | Should -BeTrue
        Test-GSyncProtectedPath -Path '/repo/logs/run.log' | Should -BeTrue
        Test-GSyncProtectedPath -Path '/repo/src/program.ps1' | Should -BeFalse
    }
}

Describe 'Remove-JunkFiles' {
    BeforeEach {
        $script:tmp = Join-Path ([System.IO.Path]::GetTempPath()) ('gsync-junk-' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path (Join-Path $script:tmp 'logs') -Force | Out-Null
        'junk' | Set-Content -LiteralPath (Join-Path $script:tmp 'scratch.tmp') -Encoding UTF8
        'log' | Set-Content -LiteralPath (Join-Path (Join-Path $script:tmp 'logs') 'keep.tmp') -Encoding UTF8
    }

    AfterEach {
        Remove-Item -LiteralPath $script:tmp -Recurse -Force -ErrorAction SilentlyContinue
    }

    It 'a dry run deletes nothing' {
        Remove-JunkFiles -Patterns @('*.tmp') -RestrictDirs @($script:tmp) -Confirm $false -DryRun
        Test-Path -LiteralPath (Join-Path $script:tmp 'scratch.tmp') | Should -BeTrue
    }

    It 'deletes junk outside protected paths and leaves protected files' {
        Remove-JunkFiles -Patterns @('*.tmp') -RestrictDirs @($script:tmp) -Confirm $false
        Test-Path -LiteralPath (Join-Path $script:tmp 'scratch.tmp') | Should -BeFalse
        Test-Path -LiteralPath (Join-Path (Join-Path $script:tmp 'logs') 'keep.tmp') | Should -BeTrue
    }
}

Describe 'Find-LargeFiles' {
    It 'reports files above a threshold and excludes listed directories' {
        $tmp = Join-Path ([System.IO.Path]::GetTempPath()) ('gsync-large-' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path (Join-Path $tmp 'node_modules') -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $tmp 'big.bin') -Value ('x' * 2048) -Encoding UTF8
        Set-Content -LiteralPath (Join-Path (Join-Path $tmp 'node_modules') 'dep.bin') -Value ('x' * 2048) -Encoding UTF8
        Push-Location -LiteralPath $tmp
        try {
            $found = @(Find-LargeFiles -ThresholdMB 0.001 -ExcludeDirs @('node_modules'))
            ($found | ForEach-Object { $_.Name }) | Should -Contain 'big.bin'
            ($found | ForEach-Object { $_.Name }) | Should -Not -Contain 'dep.bin'
        } finally {
            Pop-Location
            Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}
