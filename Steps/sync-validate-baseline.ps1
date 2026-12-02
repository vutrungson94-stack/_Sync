#Requires -Version 5.1
# Steps/sync-validate-baseline.ps1 - Sync step: validates process baseline adoption.
#
# Runs during the post-sync phase. Loads ProcessMetrics, compares the newest
# trend sample against the committed adoptionFloor in Tests/process-baseline.json,
# and reports any class that has fallen below floor. Best-effort: a failed
# validation logs a warning but does not fail the sync.

param(
    [Parameter(Mandatory)][string]$Root,
    [string]$BaselinePath = 'Tests/process-baseline.json',
    [string]$TrendPath    = 'Tests/process-trend.jsonl'
)

Set-StrictMode -Version 1.0

# Ensure locale resolver is available so all user-facing messages go through
# Get-LocaleMessage (keeps i18nProseCoverage adoption at 100%).
$localeModule = Join-Path (Split-Path $PSScriptRoot -Parent) 'Modules/Locale.psm1'
if (Test-Path -LiteralPath $localeModule -PathType Leaf) {
    Import-Module $localeModule -Force -Global -DisableNameChecking -ErrorAction SilentlyContinue
}

$syncRoot = (Resolve-Path $Root).Path
$baselineFull = Join-Path $syncRoot $BaselinePath
$trendFull    = Join-Path $syncRoot $TrendPath

if (-not (Test-Path -LiteralPath $baselineFull -PathType Leaf)) {
    $msg = Get-LocaleMessage -Key 'gsync.step.baselineNotFound' -MessageArgs @($baselineFull)
    Write-Log $msg -Level Warn
    exit 0
}

# Ensure ProcessMetrics is loaded for Get-SyncProcessMetrics / Get-SyncProcessTrend
$pmPath = Join-Path $syncRoot 'Modules/ProcessMetrics.psm1'
if (Test-Path -LiteralPath $pmPath -PathType Leaf) {
    Import-Module $pmPath -Force -Global -DisableNameChecking -ErrorAction SilentlyContinue
} else {
    $msg = Get-LocaleMessage -Key 'gsync.step.baselineMetricsNotFound' -MessageArgs @($pmPath)
    Write-Log $msg -Level Warn
    exit 0
}

$metrics = Get-SyncProcessMetrics -ToolRoot $syncRoot
$trend   = Get-SyncProcessTrend -ToolRoot $syncRoot -Last 1

$baseline = Get-Content -LiteralPath $baselineFull -Raw -Encoding UTF8 | ConvertFrom-Json
$floor = $baseline.adoptionFloor

$failures = @()
foreach ($c in @($metrics.Classes | Where-Object { $_.Measured })) {
    $className = $c.Class
    $entry = $floor.PSObject.Properties[$className]
    if (-not $entry) { continue }
    $minAdoption = [double]$entry.Value.minAdoption
    $current     = [double]$c.Adoption
    if ($current -lt $minAdoption) {
        $failures += [PSCustomObject]@{ Class = $className; Floor = $minAdoption; Adoption = $current; Gap = [math]::Round($minAdoption - $current, 4) }
    }
}

if ($failures.Count -gt 0) {
    foreach ($f in $failures) {
        Write-Log (Get-LocaleMessage -Key 'gsync.step.baselineBelowFloor' -MessageArgs @($f.Class, $f.Adoption, $f.Floor, $f.Gap)) -Level Warn
    }
    exit 0
}

$msg = Get-LocaleMessage -Key 'gsync.step.baselinePassed'
Write-Log $msg -Level Info
exit 0
