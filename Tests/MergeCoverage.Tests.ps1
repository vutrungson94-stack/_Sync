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
<?xml version="1.0"?><coverage><packages><package name="a"><classes><class filename="a.ps1"><lines><line number="1" hits="1"/><line number="2" hits="0"/></lines></class></classes></package></packages></coverage>
'@ | Set-Content -LiteralPath (Join-Path $script:Dir 'coverage-shard-1.xml') -Encoding utf8
        @'
<?xml version="1.0"?><coverage><packages><package name="b"><classes><class filename="b.ps1"><lines><line number="1" hits="1"/></lines></class></classes></package></packages></coverage>
'@ | Set-Content -LiteralPath (Join-Path $script:Dir 'coverage-shard-2.xml') -Encoding utf8
    }

    It 'merges shard XMLs and enforces the floor' {
        $out = Join-Path $script:Dir 'coverage.xml'
        & pwsh -NoProfile -File (Join-Path $script:Root 'Tests/Merge-Coverage.ps1') -InputPath $script:Dir -OutputPath $out -Floor 60
        $LASTEXITCODE | Should -Be 0
        [xml]$doc = Get-Content -LiteralPath $out -Raw
        [int]$doc.coverage.'lines-valid' | Should -Be 3
        [int]$doc.coverage.'lines-covered' | Should -Be 2
    }

    It 'fails when merged coverage is below the floor' {
        $out = Join-Path $script:Dir 'coverage-low.xml'
        & pwsh -NoProfile -File (Join-Path $script:Root 'Tests/Merge-Coverage.ps1') -InputPath $script:Dir -OutputPath $out -Floor 90
        $LASTEXITCODE | Should -Be 1
    }
}