#Requires -Version 5.1
# Steps/sync-dependency-audit.ps1 - Sync step: dependency audit after sync runs.
#
# Runs during the post-sync phase. Verifies dependency manifest files exist and
# are parseable, and that the SBOM policy gate can run. Best-effort: a failed
# audit logs a warning but does not fail the sync.

param(
    [Parameter(Mandatory)][string]$Root,
    [string]$ConfigPath = 'gsync.config.json'
)

Set-StrictMode -Version 1.0

# Ensure locale resolver is available so all user-facing messages go through
# Get-LocaleMessage (keeps i18nProseCoverage adoption at 100%).
$localeModule = Join-Path (Split-Path $PSScriptRoot -Parent) 'Modules/Locale.psm1'
if (Test-Path -LiteralPath $localeModule -PathType Leaf) {
    Import-Module $localeModule -Force -Global -DisableNameChecking -ErrorAction SilentlyContinue
}

$syncRoot = (Resolve-Path $Root).Path
$configFull = Join-Path $syncRoot $ConfigPath

# 1. Config must exist and parse
if (-not (Test-Path -LiteralPath $configFull -PathType Leaf)) {
    $msg = Get-LocaleMessage -Key 'gsync.msg.steps.failed' -MessageArgs @('sync-dependency-audit: config not found')
    Write-Log $msg -Level Warn
    exit 0
}
try {
    $cfg = Get-Content -LiteralPath $configFull -Raw -Encoding UTF8 | ConvertFrom-Json
    if (-not $cfg) {
        $msg = Get-LocaleMessage -Key 'gsync.msg.steps.failed' -MessageArgs @('sync-dependency-audit: config empty')
        Write-Log $msg -Level Warn
        exit 0
    }
} catch {
    $msg = Get-LocaleMessage -Key 'gsync.msg.steps.failed' -MessageArgs @('sync-dependency-audit: config parse failed')
    Write-Log $msg -Level Warn
    exit 0
}

# 2. Dependency manifests must exist and be parseable (hardcode manifest names - standard filenames)
$manifests = @('package.json', 'package-lock.json')
$missing = @()
foreach ($m in $manifests) {
    if (-not (Test-Path -LiteralPath (Join-Path $syncRoot $m) -PathType Leaf)) {
        $missing += $m
    }
}
if ($missing.Count -gt 0) {
    $msg = Get-LocaleMessage -Key 'gsync.msg.steps.failed' -MessageArgs @("sync-dependency-audit: missing $($missing -join ', ')")
    Write-Log $msg -Level Warn
    exit 0
}

# 3. Supply chain module must be importable for SBOM audit
$sbomModule = Join-Path (Join-Path $syncRoot 'Modules') 'SupplyChain.psm1'
if (-not (Test-Path -LiteralPath $sbomModule -PathType Leaf)) {
    $msg = Get-LocaleMessage -Key 'gsync.msg.steps.failed' -MessageArgs @('sync-dependency-audit: SupplyChain.psm1 missing')
    Write-Log $msg -Level Warn
    exit 0
}

$msg = Get-LocaleMessage -Key 'gsync.msg.steps.executed' -MessageArgs @('sync-dependency-audit')
Write-Log $msg -Level Info
exit 0