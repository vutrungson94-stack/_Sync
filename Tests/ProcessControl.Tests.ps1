#Requires -Version 5.1
#Requires -Module Pester

# ProcessControl.Tests.ps1 — an SLO must refuse to speak without incidents.

$bootstrapPath = Join-Path $PSScriptRoot '_TestBootstrap.ps1'
if (Test-Path $bootstrapPath) { . $bootstrapPath }
Set-StrictMode -Version 1.0

Describe 'Incident feed and SLO' {
    BeforeAll {
        $script:Root = (Resolve-Path (Split-Path -Parent $PSScriptRoot)).Path
        Import-Module (Join-Path $script:Root 'Modules/Locale.psm1') -Force -DisableNameChecking -ErrorAction SilentlyContinue
        Import-Module (Join-Path $script:Root 'Modules/ProcessControl.psm1') -Force -DisableNameChecking -ErrorAction Stop
        $script:Ledger = Join-Path $TestDrive 'incident-ledger.json'
        $issues = @()
        foreach ($n in 1..5) {
            $issues += [pscustomobject]@{
                number = $n
                title = "incident $n"
                state = 'CLOSED'
                createdAt = (Get-Date).ToUniversalTime().AddDays(-10).ToString('o')
                closedAt = (Get-Date).ToUniversalTime().AddDays(-10).AddMinutes(60 + $n).ToString('o')
                labels = @(@{ name = 'SEV3' }, @{ name = $(if ($n -eq 1) { 'escaped' } else { 'internal' }) })
            }
        }
        $script:InputPath = Join-Path $TestDrive 'issues.json'
        $issues | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $script:InputPath -Encoding utf8
    }

    It 'imports explicit issue records and deduplicates them' {
        $dry = Import-GSyncIncidentFeed -InputPath $script:InputPath -LedgerPath $script:Ledger -DryRun
        $dry.Added | Should -Be 5
        Test-Path -LiteralPath $script:Ledger | Should -BeFalse
        $real = Import-GSyncIncidentFeed -InputPath $script:InputPath -LedgerPath $script:Ledger
        $real.Added | Should -Be 5
        $again = Import-GSyncIncidentFeed -InputPath $script:InputPath -LedgerPath $script:Ledger
        $again.Added | Should -Be 0
    }

    It 'computes escape rate and p95 MTTR from real records' {
        $stats = Get-GSyncIncidentStats -LedgerPath $script:Ledger
        $stats.Resolved | Should -Be 5
        $stats.Escaped | Should -Be 1
        $stats.EscapeRatePct | Should -Be 20
        $stats.MttrP95Minutes | Should -BeGreaterThan 60
    }

    It 'reports insufficient-data when there is no incident feed' {
        $emptyLedger = Join-Path $TestDrive 'empty-ledger.json'
        @{ schema = 'gsync.incident-ledger.v1'; incidents = @() } | ConvertTo-Json | Set-Content -LiteralPath $emptyLedger -Encoding utf8
        $cfg = @{ slo = @{ enabled = $true; minIncidents = 5 } }
        $result = Test-GSyncIncidentSlo -LedgerPath $emptyLedger -Config $cfg
        $result.Status | Should -Be 'insufficient-data'
    }

    It 'evaluates a target only once enough incidents exist (falsifiability)' {
        $cfg = @{ slo = @{ enabled = $true; minIncidents = 5; maxEscapeRatePct = 50; maxMttrMinutes = 1000 } }
        (Test-GSyncIncidentSlo -LedgerPath $script:Ledger -Config $cfg).Status | Should -Be 'ok'
        $strict = @{ slo = @{ enabled = $true; minIncidents = 5; maxEscapeRatePct = 10; maxMttrMinutes = 1000 } }
        $violation = Test-GSyncIncidentSlo -LedgerPath $script:Ledger -Config $strict
        $violation.Status | Should -Be 'violation'
        $violation.Findings | Should -Match 'escape rate'
    }
}

Describe 'Change-failure control chart' {
    It 'does not confuse CI change-failure rate with a production SLO' {
        $history = Join-Path $script:Root 'Tests/ci-run-history.json'
        $raw = Get-Content -LiteralPath $history -Raw | ConvertFrom-Json
        $raw.note | Should -Match 'NOT a production escape rate'
        $raw.disclaimer | Should -Match 'no claim'
    }

    It 'flags an out-of-control spike (falsifiability)' {
        $path = Join-Path $TestDrive 'spike-history.json'
        $history = Get-Content -LiteralPath (Join-Path $script:Root 'Tests/ci-run-history.json') -Raw | ConvertFrom-Json
        foreach ($r in @($history.runs | Select-Object -Last 30)) { $r.conclusion = 'failure' }
        $history | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $path -Encoding utf8
        $control = Get-GSyncChangeFailureControl -HistoryPath $path -Window 30
        $control.Sample | Should -Be 30
        $control.Rate | Should -Be 100
        $control.OutOfControl | Should -BeTrue
    }

    It 'is disabled unless explicitly enabled' {
        $result = Test-GSyncChangeFailureControl -HistoryPath (Join-Path $script:Root 'Tests/ci-run-history.json') -Config @{ slo = @{ enabled = $false } }
        $result.Status | Should -Be 'disabled'
    }
}
