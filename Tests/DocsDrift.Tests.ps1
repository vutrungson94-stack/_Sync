#Requires -Version 5.1
#Requires -Module Pester
# Docs drift gate.
#
# The independent audit of 2026-11-13 found the published story running
# ahead of the evidence: docs claiming numbers the artifacts did not contain.
# A gate cannot stop a human writing stale numbers by hand, but it CAN fail
# when the docs drift away from Tests/process-baseline.json — the file the
# floors are read from. The fingerprints below are DERIVED from the baseline,
# so when an honest ratchet raises a number the docs must move with it; if
# they do not, this gate goes red.
#
# Falsifiability fixture below plants a stale claim directly into a temp doc
# and asserts the checker reports it. A gate that cannot fail is worse than
# no gate.

Set-StrictMode -Version 1.0

Describe 'Docs drift gate (docs must not outrun the baseline)' {
    BeforeAll {
        $script:Root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
        $script:Baseline = Get-Content (Join-Path $script:Root 'Tests/process-baseline.json') -Raw -Encoding UTF8 | ConvertFrom-Json -ErrorAction Stop
        # Fingerprints are derived from the baseline, never hardcoded:
        # whatever the floors say today, the docs must carry those numbers.
        $script:Fingerprints = @(
            [pscustomobject]@{ File = 'Docs/Process-Adoption.md'; MustContain = @(
                "$($script:Baseline.core.testsTotal) passed",
                "$($script:Baseline.adoptionFloor.platformPathLiterals.measured)",
                "$($script:Baseline.adoptionFloor.localeKeyWiring.measured)",
                "$($script:Baseline.adoptionFloor.i18nProseCoverage.measured)",
                "minCommandCoverage = $($script:Baseline.coverage.minCommandCoverage)",
                "$($script:Baseline.coverage.measuredCommandCoverage)%"
            ) },
            [pscustomobject]@{ File = 'Docs/CMMI-L5-Assessment.md'; MustContain = @(
                "$($script:Baseline.core.testsTotal) tests",
                "$($script:Baseline.adoptionFloor.platformPathLiterals.measured)",
                "$($script:Baseline.adoptionFloor.localeKeyWiring.measured)",
                "$($script:Baseline.adoptionFloor.i18nProseCoverage.measured)"
            ) }
        )
        $script:FindDrifts = {
            param([string]$Root, [object[]]$Fingerprints)
            $missing = @()
            foreach ($f in $Fingerprints) {
                $path = Join-Path $Root $f.File
                if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
                    $missing += "$($f.File): missing"
                    continue
                }
                $text = Get-Content -LiteralPath $path -Raw -Encoding UTF8
                foreach ($claim in $f.MustContain) {
                    if ($text -notmatch [regex]::Escape([string]$claim)) {
                        $missing += "$($f.File): missing fingerprint '$claim'"
                    }
                }
            }
            return @($missing)
        }
    }

    It 'the live docs carry the baseline fingerprints' {
        $missing = @(& $script:FindDrifts $script:Root $script:Fingerprints)
        if ($missing.Count -gt 0) {
            $missing | ForEach-Object { Write-Host "DRIFT: $_" }
        }
        $missing.Count | Should -Be 0
    }

    It 'fails loudly when a doc claim drifts from the baseline (falsifiability)' {
        $tmp = Join-Path ([System.IO.Path]::GetTempPath()) ('gsync-docdrift-' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path (Join-Path $tmp 'Docs') -Force | Out-Null
        try {
            $live = Join-Path $script:Root 'Docs/Process-Adoption.md'
            $liveText = Get-Content -LiteralPath $live -Raw -Encoding UTF8
            $claim = [string]$script:Baseline.adoptionFloor.i18nProseCoverage.measured
            $stale = $liveText -replace [regex]::Escape($claim), '298/371'
            $stale | Should -Not -Be $liveText -Because 'the fixture must actually plant a stale claim'
            Set-Content -LiteralPath (Join-Path $tmp 'Docs/Process-Adoption.md') -Value $stale -Encoding UTF8
            $drifts = @(& $script:FindDrifts $tmp @($script:Fingerprints | Where-Object { $_.File -eq 'Docs/Process-Adoption.md' }))
            $drifts.Count | Should -BeGreaterThan 0
            ($drifts -join "`n") | Should -Match ([regex]::Escape($claim))
        } finally {
            Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}
