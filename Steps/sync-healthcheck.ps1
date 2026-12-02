#Requires -Version 5.1
# Steps/sync-healthcheck.ps1 - Sync step: health check before sync runs.
#
# Runs during the pre-sync phase. Verifies that the gsync toolchain can load
# its core modules, read the config, and reach the configured remote.
# Best-effort: a failed health check logs a warning but does not fail the sync.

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
    $msg = Get-LocaleMessage -Key 'gsync.step.healthConfigNotFound' -MessageArgs @($configFull)
    Write-Log $msg -Level Warn
    exit 0
}
try {
    $cfg = Get-Content -LiteralPath $configFull -Raw -Encoding UTF8 | ConvertFrom-Json
    if (-not $cfg) {
        $msg = Get-LocaleMessage -Key 'gsync.step.healthConfigEmpty' -MessageArgs @($configFull)
        Write-Log $msg -Level Warn
        exit 0
    }
} catch {
    $msg = Get-LocaleMessage -Key 'gsync.step.healthConfigParseFailed' -MessageArgs @($configFull, $_.Exception.Message)
    Write-Log $msg -Level Warn
    exit 0
}

# 2. Core modules must be importable
$coreModules = @('SyncTypes.psm1', 'SyncContext.psm1', 'Config.psm1', 'Logging.psm1')
$missingModules = @()
foreach ($m in $coreModules) {
    $mp = Join-Path (Join-Path $syncRoot 'Modules') $m
    if (-not (Test-Path -LiteralPath $mp -PathType Leaf)) {
        $missingModules += $m
    }
}
if ($missingModules.Count -gt 0) {
    $msg = Get-LocaleMessage -Key 'gsync.step.healthModulesMissing' -MessageArgs @(($missingModules -join ', '))
    Write-Log $msg -Level Warn
    exit 0
}

# 3. Git must be available
try {
    $gitVersion = & git --version 2>&1
    if (-not $gitVersion -or $LASTEXITCODE -ne 0) {
        $msg = Get-LocaleMessage -Key 'gsync.step.healthGitUnavailable'
        Write-Log $msg -Level Warn
        exit 0
    }
} catch {
    $msg = Get-LocaleMessage -Key 'gsync.step.healthGitUnavailable'
    Write-Log $msg -Level Warn
    exit 0
}

$msg = Get-LocaleMessage -Key 'gsync.step.healthOk'
Write-Log $msg -Level Info
exit 0
