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
<?xml version="1.0"?><report><package name="a"><sourcefile name="a.ps1"><line nr="1" mi="1" ci="1"/><line nr="2" mi="1" ci="0"/></sourcefile></package></report>
'@ | Set-Content -LiteralPath (Join-Path $script:Dir 'coverage-shard-1.xml') -Encoding utf8
        @'
<?xml version="1.0"?><report><package name="b"><sourcefile name="b.ps1"><line nr="1" mi="0" ci="1"/></sourcefile></package></report>
'@ | Set-Content -LiteralPath (Join-Path $script:Dir 'coverage-shard-2.xml') -Encoding utf8
    }

    It 'merges shard XMLs and enforces the floor' {
        $out = Join-Path $script:Dir 'coverage.xml'
        & pwsh -NoProfile -File (Join-Path $script:Root 'Tests/Merge-Coverage.ps1') -InputPath $script:Dir -OutputPath $out -Floor 40
        $LASTEXITCODE | Should -Be 0
        [xml]$doc = Get-Content -LiteralPath $out -Raw
        $lines = @($doc.report.package.sourcefile.line)
        $covered = 0; $missed = 0
        foreach ($l in $lines) { $covered += [int]$l.ci; $missed += [int]$l.mi }
        $covered | Should -Be 2
        $missed | Should -Be 2
    }

    It 'fails when merged coverage is below the floor' {
        $out = Join-Path $script:Dir 'coverage-low.xml'
        & pwsh -NoProfile -File (Join-Path $script:Root 'Tests/Merge-Coverage.ps1') -InputPath $script:Dir -OutputPath $out -Floor 90
        $LASTEXITCODE | Should -Be 1
    }
}