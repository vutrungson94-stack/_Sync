#Requires -Version 5.1
# AiCommit.Tests.ps1 - Verify commit-message generator meets traceability standard:
# every commit must carry a mandatory "why" body and never leak raw code snippets
# into the subject line.
Import-Module (Join-Path $PSScriptRoot '../Modules/ModuleBootstrap.ps1') -Force -DisableNameChecking -Scope Global
Import-Module (Join-Path $PSScriptRoot '../Modules/AiCommit.psm1') -Force -DisableNameChecking -Scope Global

Describe "AiCommit - Get-HeuristicCommitMessage traceability" {
    It "never leaks raw code snippets into subject" {
        $diff = [string[]]@(
            '@@ -1,3 +1,4 @@'
            ' const chromeFlags = ['
            'SPACE const anotherFlag = true'
        ) -join "`n"
        $msg = Get-HeuristicCommitMessage -Files @('Modules/AiCommit.psm1') -Diff $diff
        $subject = ($msg -split "`r?`n")[0]
        Write-Host ("SUBJECT: $subject")
        $subject | Should -Not -Match 'chromeFlags'
        $subject | Should -Not -Match 'const.*\['
    }

    It "body always contains a mandatory Why bullet" {
        $diff = [string[]]@('some change') -join "`n"
        $msg = Get-HeuristicCommitMessage -Files @('Modules/AiCommit.psm1') -Diff $diff
        $bodyLines = ($msg -split "`r?`n")
        $whyLines = @($bodyLines | Where-Object { $_ -match '^\s*- Why:' })
        $whyLines.Count | Should -BeGreaterThan 0
    }

    It "traces CAR ref found in added diff lines" {
        $diff = [string[]]@(
            '@@ -1 +1 @@'
            '+ # Closes CAR-2026-11-16-001 fix gated path'
        ) -join "`n"
        $msg = Get-HeuristicCommitMessage -Files @('Modules/SyncSafety.psm1') -Diff $diff
        $msg | Should -Match 'CAR-2026-11-16-001'
        $msg | Should -Match 'Traceability: CAR-2026-11-16-001'
    }

    It "traces ADR ref found in added diff lines" {
        $diff = [string[]]@(
            '@@ -1 +1 @@'
            '+ # Implements ADR-0006 plugin signature'
        ) -join "`n"
        $msg = Get-HeuristicCommitMessage -Files @('Modules/PluginSecurity.psm1') -Diff $diff
        $msg | Should -Match 'ADR-0006'
        $msg | Should -Match 'Traceability: ADR-0006'
    }

    It "subject follows conventional-commit format with scope" {
        $msg = Get-HeuristicCommitMessage -Files @('Modules/SyncContext.psm1')
        $subject = ($msg -split "`r?`n")[0]
        $subject | Should -Match '^(fix|refactor|feat|test|ci|docs|chore)\(.*\):'
    }

    It "single file subject names that file" {
        $msg = Get-HeuristicCommitMessage -Files @('Modules/AiCommit.psm1')
        $subject = ($msg -split "`r?`n")[0]
        $subject | Should -Match 'AiCommit\.psm1'
    }
}
