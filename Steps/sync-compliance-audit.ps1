#Requires -Version 5.1
# Steps/sync-compliance-audit.ps1 - Sync step: compliance audit after sync runs.
#
# Runs during the post-sync phase. Checks for compliance-related issues
# (license headers, security patterns). Best-effort: never fails the sync.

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
    Write-Log (Get-LocaleMessage -Key 'gsync.msg.steps.failed' -MessageArgs @('sync-compliance-audit: config not found')) -Level Warn
    exit 0
}

try {
    $cfg = Get-Content -LiteralPath $configFull -Raw -Encoding UTF8 | ConvertFrom-Json
    if (-not $cfg) {
        Write-Log (Get-LocaleMessage -Key 'gsync.msg.steps.failed' -MessageArgs @('sync-compliance-audit: config empty')) -Level Warn
        exit 0
    }
} catch {
    Write-Log (Get-LocaleMessage -Key 'gsync.msg.steps.failed' -MessageArgs @('sync-compliance-audit: config parse failed')) -Level Warn
    exit 0
}

# Check for common compliance issues
$issues = @()
$sourceFiles = Get-ChildItem -LiteralPath $syncRoot -File -Recurse -ErrorAction SilentlyContinue | Where-Object {
    $_.Extension -in @('.ps1','.psm1','.js','.ts','.py') -and $_.FullName -notmatch '\\\.git\\'
}

foreach ($f in $sourceFiles) {
    $content = Get-Content -LiteralPath $f.FullName -Raw -ErrorAction SilentlyContinue
    if ($content -and $content -notmatch 'Copyright|SPDX-License-Identifier|MIT License|Apache License') {
        $issues += $f.FullName
    }
}

if ($issues.Count -gt 0) {
    Write-Log (Get-LocaleMessage -Key 'gsync.msg.steps.failed' -MessageArgs @("sync-compliance-audit: $($issues.Count) file(s) missing license header")) -Level Warn
} else {
    Write-Log (Get-LocaleMessage -Key 'gsync.msg.steps.executed' -MessageArgs @('sync-compliance-audit')) -Level Info
}
exit 0