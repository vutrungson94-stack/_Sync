#Requires -Version 5.1
#Requires -Module Pester
# SmartCommitRules is part of the AutoCommit path. The old file was called
# "dbg"; the debug name hid a real behavioural guard, so it is renamed and
# pinned as a contract test.

BeforeAll {
    $script:Root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
    $null = Import-Module (Join-Path $script:Root 'Modules/Logging.psm1') -Force -DisableNameChecking
    $null = Import-Module (Join-Path $script:Root 'Modules/SmartCommitRules.psm1') -Force -DisableNameChecking
}

Describe 'SmartCommitRules exclusions' {
    It 'rejects an excluded extension' {
        $cfg = @{ autoCommit = @{ excludedExtensions = @('.tmp'); excludedDirectories = @('bin/') } }
        Test-SmartCommitRules -Path 'a.tmp' -Status 'A' -Config $cfg | Should -BeFalse
    }

    It 'accepts a normal source file' {
        $cfg = @{ autoCommit = @{ excludedExtensions = @('.tmp'); excludedDirectories = @('bin/') } }
        Test-SmartCommitRules -Path 'src/app.ps1' -Status 'A' -Config $cfg | Should -BeTrue
    }
}
