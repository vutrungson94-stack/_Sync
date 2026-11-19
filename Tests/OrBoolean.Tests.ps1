#Requires -Version 5.1
#Requires -Module Pester
# Boolean -or assignment ratchet.
#
# PowerShell's -or returns a BOOLEAN, not the first truthy operand. So
# `$url = $a -or $b` assigns $true/$false, not a value. Ten sites shipped that
# way (alert webhook/slack/teams/email URLs, deploy target name/onFailure/
# timeout/exit code, AI endpoint/model) and every one of them was broken in
# production while the suite stayed green, because no test asserted the value
# that reached the transport.
#
# A gate is the only thing that keeps the class from coming back, so this file
# fails when a shipped script assigns a plain `-or` expression to a variable.
# Boolean expressions are fine and are excluded: a line containing `-and`, or
# parentheses, is a computed condition, not a value selection.

Set-StrictMode -Version 1.0

Describe 'Boolean -or assignment ratchet (no "$x = $a -or $b")' {

    BeforeAll {
        $script:SyncRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
        $script:Files = @(Get-ChildItem -LiteralPath $script:SyncRoot -Recurse -File -Force |
            Where-Object { $_.Extension -in @('.ps1', '.psm1', '.psd1') } |
            Where-Object { $_.FullName -notmatch '\\\.git\\|\\\.sync_snapshots|\\TestResults\\|\\\.tools\\|\\bin\\|\\obj\\' })
    }

    It 'has at least one shipped script to scan' {
        $script:Files.Count | Should -BeGreaterThan 0
    }

    It 'contains no boolean -or assigned to a value variable' {
        $offenders = @()
        foreach ($f in $script:Files) {
            $lineNo = 0
            foreach ($line in Get-Content -LiteralPath $f.FullName) {
                $lineNo++
                if ($line -notmatch '^\s*\$\w+\s*=\s+') { continue }
                if ($line -notmatch '\s-or\s+') { continue }
                if ($line -match '\s-and\s+') { continue }
                if ($line -match '[()]') { continue }
                $offenders += "$($f.Name):$lineNo $($line.Trim())"
            }
        }
        if ($offenders.Count -gt 0) {
            $offenders | ForEach-Object { Write-Host "OR-BOOL: $_" }
        }
        $offenders.Count | Should -Be 0 -Because '-or returns a Boolean; use if/else to pick a value'
    }
}