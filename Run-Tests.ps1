#Requires -Version 5.1

<#
.SYNOPSIS
    Run-Tests.ps1 — Full Pester batch runner for _Sync platform.
#>
param(
    [string]$TestPath = (Join-Path $PSScriptRoot 'Tests'),
    [string]$OutputPath = (Join-Path $PSScriptRoot 'TestResults'),
    [string]$LogLevel = 'Info',
    [int]$Shard = 0,
    [int]$ShardCount = 1,
    [string[]]$IncludeTests = @(),
    [string[]]$ExcludeTests = @(),
    [switch]$Coverage,
    [string]$CoverageOutputPath = '',
    [double]$MinCoveragePct = 0
)

# The locale resolver: the tool speaks the operator's language.
$localeModuleFile = Join-Path (Join-Path $PSScriptRoot 'Modules') 'Locale.psm1'
if (Test-Path -LiteralPath $localeModuleFile) {
    Import-Module $localeModuleFile -Force -Global -DisableNameChecking -ErrorAction SilentlyContinue
}

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 1.0

$Root = $PSScriptRoot

function Clear-TestArtifacts {
    param([string]$Root)
    $patterns = @('coverage.xml', 'results-junit.xml', 'gsync_tests_*.json', '*.test.log', '*.run.log')
    foreach ($pat in $patterns) {
        Get-ChildItem -LiteralPath $Root -Filter $pat -File -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -ne 'process-baseline.json' -and $_.Name -ne 'gtest.config.json' } |
            Remove-Item -Force -ErrorAction SilentlyContinue
    }
    $tr = Join-Path $Root 'TestResults'
    if (Test-Path -LiteralPath $tr -PathType Container) {
        Get-ChildItem -LiteralPath $tr -File -ErrorAction SilentlyContinue | Remove-Item -Force -ErrorAction SilentlyContinue
    }
}
Clear-TestArtifacts -Root $Root
Clear-TestArtifacts -Root (Split-Path $Root -Parent)

$corePath = Join-Path $Root 'Core'
$modulesPath = Join-Path $Root 'Modules'

$coreModules = @(
    'SyncTypes.psm1',
    'SyncContext.psm1',
    'SyncEventManager.psm1',
    'SyncRollback.psm1'
)

foreach ($mod in $coreModules) {
    $path = Join-Path $corePath $mod
    if (Test-Path $path) {
        Import-Module $path -Force -DisableNameChecking -Scope Global -ErrorAction SilentlyContinue
    }
}

$syncTypes = Join-Path $corePath 'SyncTypes.psm1'
if (Test-Path $syncTypes) {
    $st = Import-Module $syncTypes -Force -PassThru -DisableNameChecking -ErrorAction SilentlyContinue
    if ($st) {
        $constants = $st.SessionState.PSVariable.Get('SyncConstants')
        if ($constants) {
            $global:SyncConstants = $constants.Value
        }
        $errorCats = $st.SessionState.PSVariable.Get('SyncErrorCategories')
        if ($errorCats) {
            $global:SyncErrorCategories = $errorCats.Value
        }
    }
}

$mocksPath = Join-Path $Root 'Tests/Mocks.ps1'
if (Test-Path $mocksPath) {
    . $mocksPath
    Get-Command -CommandType Function | ForEach-Object {
        $name = $_.Name
        $fn = Get-Item -Path ("function:\{0}" -f $name) -ErrorAction SilentlyContinue
        if ($fn) {
            $sb = $fn.ScriptBlock
            Set-Content -Path ("function:\global:{0}" -f $name) -Value $sb
        }
    }
}

# Sharded runs execute test files in a different order than the full suite.
# Some modules read $global:GSync under StrictMode; initialize a non-interactive
# default so a shard does not depend on another test file setting it first.
if (-not (Get-Variable -Name GSync -Scope Global -ErrorAction SilentlyContinue)) {
    $global:GSync = [PSCustomObject]@{ No = $false; Yes = $false; NonInteractive = $true }
}
if (-not (Get-Variable -Name tmp -Scope Global -ErrorAction SilentlyContinue)) {
    $global:tmp = Join-Path ([System.IO.Path]::GetTempPath()) 'gsync-runner-tmp'
    New-Item -ItemType Directory -Path $global:tmp -Force | Out-Null
}

if (-not (Get-Module Pester -ListAvailable)) {
    Write-Host (Get-LocaleMessage -Key 'gsync.msg.test.pesterMissing') -ForegroundColor Red
    exit 1
}

if (-not (Test-Path $TestPath)) {
    Write-Host (Get-LocaleMessage -Key 'gsync.msg.test.pathNotFound' -MessageArgs @($TestPath)) -ForegroundColor Red
    exit 1
}

if (-not (Test-Path $OutputPath)) {
    New-Item -ItemType Directory -Path $OutputPath -Force | Out-Null
}

$timestamp = Get-Date -Format 'yyyyMMdd_HHmmss'
$xmlPath = Join-Path $OutputPath "gsync_tests_${timestamp}.xml"
$jsonPath = Join-Path $OutputPath "gsync_tests_${timestamp}.json"

$testFiles = @(Get-ChildItem -Path $TestPath -Filter '*.Tests.ps1' | Sort-Object FullName)
if ($IncludeTests.Count -gt 0) {
    $IncludeTests = @($IncludeTests | ForEach-Object { [string]$_ -split '[,;]' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    $testFiles = @($testFiles | Where-Object { $IncludeTests -contains $_.Name })
}
if ($ExcludeTests.Count -gt 0) {
    $ExcludeTests = @($ExcludeTests | ForEach-Object { [string]$_ -split '[,;]' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    $testFiles = @($testFiles | Where-Object { $ExcludeTests -notcontains $_.Name })
}
if ($ShardCount -gt 1) {
    $allFiles = @($testFiles)
    $testFiles = @()
    for ($i = 0; $i -lt $allFiles.Count; $i++) {
        if (($i % $ShardCount) -eq ($Shard - 1)) { $testFiles += $allFiles[$i] }
    }
}
if ($testFiles.Count -eq 0) {
    # A checkout with no tests is an infrastructure failure, not a green build:
    # a silent pass made empty-test CI jobs look green (audited 2026-11-13).
    Write-Error (Get-LocaleMessage -Key 'gsync.msg.test.noTestFiles' -MessageArgs @($TestPath))
    exit 2
}

Write-Host (Get-LocaleMessage -Key 'gsync.msg.test.running' -MessageArgs @($($testFiles.Count))) -ForegroundColor Cyan
Write-Host (Get-LocaleMessage -Key 'gsync.msg.test.paths' -MessageArgs @($($testFiles.FullName -join ', '))) -ForegroundColor DarkGray

$testPaths = $testFiles.FullName

Import-Module Pester -MinimumVersion 5.0.0 -ErrorAction Stop

$cfg = [PesterConfiguration]::Default
$cfg.Run.Path        = $testPaths
$cfg.Run.PassThru    = $true
$cfg.Run.Exit        = $false
$cfg.Output.Verbosity = 'Normal'

if ($Coverage) {
    $cfg.CodeCoverage.Enabled = $true
    $cfg.CodeCoverage.Path = @((Join-Path $Root 'Modules'), (Join-Path $Root 'Core'))
    $cfg.CodeCoverage.RecursePaths = $true
    if ($ShardCount -gt 1) {
        $cfg.CodeCoverage.OutputPath = if ($CoverageOutputPath) { $CoverageOutputPath } else { Join-Path $OutputPath ("coverage-shard-$Shard.xml") }
        $cfg.CodeCoverage.CoveragePercentTarget = 0
    }
    else {
        $cfg.CodeCoverage.OutputPath = if ($CoverageOutputPath) { $CoverageOutputPath } else { Join-Path $Root 'coverage.xml' }
        $cfg.CodeCoverage.CoveragePercentTarget = $MinCoveragePct
    }
}

$result = Invoke-Pester -Configuration $cfg

$passCount = $result.PassedCount
$failCount = $result.FailedCount
$skipCount = $result.SkippedCount

$total = $passCount + $failCount + $skipCount
$summary = [PSCustomObject]@{
    Timestamp        = (Get-Date).ToString('o')
    TotalFiles       = $testFiles.Count
    TotalTests       = $total
    Passed           = $passCount
    Failed           = $failCount
    Skipped          = $skipCount
    PassRatePercent  = if ($total -gt 0) { [math]::Round(($passCount / $total) * 100, 1) } else { 0 }
}

$summary | ConvertTo-Json -Depth 5 | Out-File $jsonPath -Encoding UTF8

# Auto-CAR: every failing test opens a corrective-action record. The record is
# an artefact of the failed gate, not a task somebody remembers to write. CI
# uploads TestResults/** (car/ included) so the records reach the runner
# afterwards; the Hygiene-style gate (Tests/CarGate.Tests.ps1) fails on records
# left open for longer than the disposition budget.
if ($failCount -gt 0) {
    $carDir = Join-Path $OutputPath 'car'
    New-Item -ItemType Directory -Path $carDir -Force | Out-Null
    foreach ($failedTest in @($result.Failed)) {
        $slug = ([string]$failedTest.ExpandedName -replace '[^A-Za-z0-9]+', '-').Trim('-')
        if ($slug.Length -gt 48) { $slug = $slug.Substring(0, 48) }
        $record = [ordered]@{
            Schema       = 'car.record.v1'
            Id           = [guid]::NewGuid().ToString('N')
            Timestamp    = (Get-Date).ToString('o')
            Category     = 'VerificationGateFailure'
            Severity     = 'High'
            Status       = 'Open'
            Suggestion   = ("Verification gate failed in test '{0}'. Gate that fired: flat Pester batch verdict (Run-Tests.ps1). Detected by: Pester." -f [string]$failedTest.ExpandedName)
            Verification = [ordered]@{
                Scope          = 'flat-batch'
                FailedTests    = @([string]$failedTest.ExpandedName)
                GateThatMissed = 'flat Pester batch verdict (Run-Tests.ps1)'
                DetectedBy     = 'Pester'
            }
        }
        $id8 = [guid]::NewGuid().ToString('N').Substring(0, 8)
        $sanitized = if ($slug) { $slug } else { $id8 }
        $carPath = Join-Path $carDir ("car-{0}-{1}.json" -f $id8, $sanitized)
        $record | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $carPath -Encoding UTF8
    }
    Write-Host ("corrective-action records opened: {0}" -f (+ $result.Failed.Count))
}
Write-Host (Get-LocaleMessage -Key 'gsync.msg.test.resultsSaved') -ForegroundColor Cyan
Write-Host (Get-LocaleMessage -Key 'gsync.msg.test.jsonPath' -MessageArgs @($jsonPath))
Write-Host (Get-LocaleMessage -Key 'gsync.msg.test.summary' -MessageArgs @($passCount, $failCount, $skipCount, $($summary.PassRatePercent))) -ForegroundColor $(if($failCount -gt 0){'Red'}else{'Green'})

Write-Host (Get-LocaleMessage -Key 'gsync.msg.test.done') -ForegroundColor Cyan
exit $(if ($failCount -gt 0) { 1 } else { 0 })
