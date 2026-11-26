#Requires -Version 5.1
#Requires -Module Pester

# CrossProject.Tests.ps1 — report-only adoption measurement. It never writes
# into the project it measures.

$bootstrapPath = Join-Path $PSScriptRoot '_TestBootstrap.ps1'
if (Test-Path $bootstrapPath) { . $bootstrapPath }
Set-StrictMode -Version 1.0

Describe 'Cross-project evidence' {
    BeforeAll {
        $script:Root = (Resolve-Path (Split-Path -Parent $PSScriptRoot)).Path
        Import-Module (Join-Path $script:Root 'Modules/CrossProject.psm1') -Force -DisableNameChecking -ErrorAction Stop
        $script:Ws = Join-Path $TestDrive 'projects'
        $script:Adopted = Join-Path $script:Ws 'adopted-repo'
        $script:Empty = Join-Path $script:Ws 'empty-repo'
        New-Item -ItemType Directory -Path (Join-Path $script:Adopted 'Tests') -Force | Out-Null
        New-Item -ItemType Directory -Path (Join-Path $script:Adopted '.github/workflows') -Force | Out-Null
        New-Item -ItemType Directory -Path $script:Empty -Force | Out-Null
        Copy-Item -LiteralPath (Join-Path $script:Root 'Tests/process-baseline.json') -Destination (Join-Path $script:Adopted 'Tests/process-baseline.json')
        @('jobs:', '  build:', '    runs-on: ubuntu-24.04', '    steps: []') | Set-Content -LiteralPath (Join-Path $script:Adopted '.github/workflows/ci.yml') -Encoding utf8
    }

    It 'recognises a project with its own baseline and CI jobs' {
        $a = Get-GSyncProjectAdoption -ProjectPath $script:Adopted
        $a.Status | Should -Be 'adopted'
        $a.Floors.Count | Should -BeGreaterOrEqual 3
        $a.TestsTotal | Should -BeGreaterThan 0
    }

    It 'reports none for a project without a baseline' {
        (Get-GSyncProjectAdoption -ProjectPath $script:Empty).Status | Should -Be 'none'
    }

    It 'writes one report with a per-project verdict' {
        $reportPath = Join-Path $TestDrive 'cross-project-report.json'
        $report = Export-GSyncCrossProjectReport -Projects @($script:Adopted, $script:Empty) -OutputPath $reportPath
        $report.summary.total | Should -Be 2
        $report.summary.adopted | Should -Be 1
        $report.summary.none | Should -Be 1
        Test-Path -LiteralPath $reportPath -PathType Leaf | Should -BeTrue
    }

    It 'does not create files inside the measured project (falsifiability)' {
        $before = @(Get-ChildItem -LiteralPath $script:Adopted -Recurse -Force -File).Count
        $null = Get-GSyncProjectAdoption -ProjectPath $script:Adopted
        @(Get-ChildItem -LiteralPath $script:Adopted -Recurse -Force -File).Count | Should -Be $before
    }
}
