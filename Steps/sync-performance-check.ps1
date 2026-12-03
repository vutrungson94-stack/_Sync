#Requires -Version 5.1
# Steps/sync-performance-check.ps1 - Sync step: performance check after sync runs.
#
# Runs during the post-sync phase. Checks for performance-related issues
# (large files, slow patterns). Best-effort: never fails the sync.

param(
    [Parameter(Mandatory)][string]$Root,
    [string]$ConfigPath = 'gsync.config.json'
)

Set-StrictMode -Version 1.0

$localeModule = Join-Path (Split-Path $PSScriptRoot -Parent) 'Modules/Locale.psm1'
if (Test-Path -LiteralPath $localeModule -PathType Leaf) {
    Import-Module $localeModule -Force -Global -DisableNameChecking -ErrorAction SilentlyContinue
}

$syncRoot = (Resolve-Path $Root).Path
$configFull = Join-Path $syncRoot $ConfigPath

if (-not (Test-Path -LiteralPath $configFull -PathType Leaf)) {
    Write-Log (Get-LocaleMessage -Key 'gsync.msg.steps.failed' -MessageArgs @('sync-performance-check: config not found')) -Level Warn
    exit 0
}

try {
    $cfg = Get-Content -LiteralPath $configFull -Raw -Encoding UTF8 | ConvertFrom-Json
    if (-not $cfg) {
        Write-Log (Get-LocaleMessage -Key 'gsync.msg.steps.failed' -MessageArgs @('sync-performance-check: config empty')) -Level Warn
        exit 0
    }
} catch {
    Write-Log (Get-LocaleMessage -Key 'gsync.msg.steps.failed' -MessageArgs @('sync-performance-check: config parse failed')) -Level Warn
    exit 0
}

# Check for large files (>10MB) that may impact performance
$largeFiles = @()
Get-ChildItem -LiteralPath $syncRoot -File -Recurse -ErrorAction SilentlyContinue | Where-Object {
    $_.Length -gt 10MB -and $_.FullName -notmatch '\\\.git\\'
} | ForEach-Object {
    $largeFiles += $_.FullName
}

if ($largeFiles.Count -gt 0) {
    Write-Log (Get-LocaleMessage -Key 'gsync.msg.steps.failed' -MessageArgs @("sync-performance-check: $($largeFiles.Count) large file(s) detected")) -Level Warn
} else {
    Write-Log (Get-LocaleMessage -Key 'gsync.msg.steps.executed' -MessageArgs @('sync-performance-check')) -Level Info
}
exit 0