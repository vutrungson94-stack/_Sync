#Requires -Version 5.1
#Requires -Module Pester

$bootstrapPath = Join-Path $PSScriptRoot '_TestBootstrap.ps1'
if (Test-Path $bootstrapPath) { . $bootstrapPath }
Set-StrictMode -Version 1.0

Describe 'Coverage merge' {
    BeforeAll {
        $script:Root = (Resolve-Path (Split-Path -Parent $PSScriptRoot)).Path
        $script:Dir = Join-Path $TestDrive 'cov'
        New-Item -ItemType Directory -Path $script:Dir -Force | Out-Null
        @'
<?xml version="1.0"?><report><package name="a"><class name="a"><method name="m" line="1"><counter type="LINE" missed="1" covered="1"/></method></class></package></report>
'@ | Set-Content -LiteralPath (Join-Path $script:Dir 'coverage-shard-1.xml') -Encoding utf8
        @'
<?xml version="1.0"?><report><package name="b"><class name="b"><method name="m" line="1"><counter type="LINE" missed="0" covered="1"/></method></class></package></report>
'@ | Set-Content -LiteralPath (Join-Path $script:Dir 'coverage-shard-2.xml') -Encoding utf8
    }

    It 'merges shard XMLs and enforces the floor' {
        $out = Join-Path $script:Dir 'coverage.xml'
        & pwsh -NoProfile -File (Join-Path $script:Root 'Tests/Merge-Coverage.ps1') -InputPath $script:Dir -OutputPath $out -Floor 60
        $LASTEXITCODE | Should -Be 0
        [xml]$doc = Get-Content -LiteralPath $out -Raw
        $counters = @($doc.report.package.class.method.counter)
        $covered = 0; $missed = 0
        foreach ($c in $counters) { $covered += [int]$c.covered; $missed += [int]$c.missed }
        $covered | Should -Be 2
        $missed | Should -Be 1
    }

    It 'fails when merged coverage is below the floor' {
        $out = Join-Path $script:Dir 'coverage-low.xml'
        & pwsh -NoProfile -File (Join-Path $script:Root 'Tests/Merge-Coverage.ps1') -InputPath $script:Dir -OutputPath $out -Floor 90
        $LASTEXITCODE | Should -Be 1
    }
}