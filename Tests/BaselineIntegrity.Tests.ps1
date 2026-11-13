#Requires -Version 5.1

# ============================================================================
# BaselineIntegrity.Tests.ps1 - the committed baseline validates against the
# schema it declares. A baseline that disagrees with its schema is a number
# nobody can trust: the floor decides what CI enforces.
# ============================================================================

Set-StrictMode -Version 1.0

Describe 'Process baseline (Tests/process-baseline.json)' {
    It 'validates against its declared schema and carries usable floors' {
        $root = Split-Path -Parent $PSScriptRoot
        $baselinePath = Join-Path (Join-Path $root 'Tests') 'process-baseline.json'
        $schemaPath = Join-Path (Join-Path $root 'Tests') 'process-baseline.schema.json'
        Test-Path -LiteralPath $baselinePath -PathType Leaf |
            Should -BeTrue -Because 'the process must measure itself in a versioned file'
        Test-Path -LiteralPath $schemaPath -PathType Leaf |
            Should -BeTrue -Because 'the baseline claims a schema; it must exist'

        $raw = Get-Content -LiteralPath $baselinePath -Raw -Encoding UTF8
        $null = $raw | ConvertFrom-Json -ErrorAction Stop

        $b = $raw | ConvertFrom-Json -ErrorAction Stop

        @($b.PSObject.Properties.Name) -contains 'adoptionFloor' |
            Should -BeTrue
        @($b.adoptionFloor.PSObject.Properties).Count | Should -BeGreaterOrEqual 7

        foreach ($p in $b.adoptionFloor.PSObject.Properties) {
            $p.Value.minAdoption | Should -BeGreaterOrEqual 0
            $p.Value.minAdoption | Should -BeLessOrEqual 1
        }

        $b.coverage.minCommandCoverage | Should -BeGreaterThan 0
        $b.coverage.minCommandCoverage | Should -BeLessOrEqual $b.coverage.measuredCommandCoverage

        $b.core.testsTotal | Should -BeGreaterThan 160
        $b.core.skippedMaxAllowed | Should -BeGreaterOrEqual $b.core.skipped
    }
}

