#Requires -Version 5.1
# Steps/sync-audit.ps1 - Sync step: validates enterprise audit trail integrity.
#
# Runs during the post-sync phase. Imports Enterprise contracts/adapters,
# runs Test-AuditChain against the configured audit file, and reports findings.
# Best-effort: a failed validation logs a warning but does not fail the sync.

param(
    [Parameter(Mandatory)][string]$Root,
    [string]$AuditFile = ''
)

Set-StrictMode -Version 1.0

# Ensure locale resolver is available so all user-facing messages go through
# Get-LocaleMessage (keeps i18nProseCoverage adoption at 100%).
$localeModule = Join-Path (Split-Path $PSScriptRoot -Parent) 'Modules/Locale.psm1'
if (Test-Path -LiteralPath $localeModule -PathType Leaf) {
    Import-Module $localeModule -Force -Global -DisableNameChecking -ErrorAction SilentlyContinue
}

# Import Enterprise module (loads all contracts + adapters including FileAuditStore)
$enterpriseModule = Join-Path (Split-Path $PSScriptRoot -Parent) 'Enterprise/Enterprise.psm1'
if (Test-Path -LiteralPath $enterpriseModule -PathType Leaf) {
    Import-Module $enterpriseModule -Force -Global -DisableNameChecking -ErrorAction SilentlyContinue
} else {
    Write-Log (Get-LocaleMessage -Key 'gsync.step.auditEnterpriseNotFound' -MessageArgs @($enterpriseModule)) -Level Warn
    exit 0
}

# Resolve audit file path
if (-not $AuditFile) {
    if ($env:GSYNC_AUDIT_FILE) {
        $AuditFile = $env:GSYNC_AUDIT_FILE
    } else {
        $AuditFile = Join-Path ([System.IO.Path]::GetTempPath()) 'gsync-enterprise-audit.jsonl'
    }
}

if (-not (Test-Path -LiteralPath $AuditFile -PathType Leaf)) {
    $msg = Get-LocaleMessage -Key 'gsync.step.auditFileNotFound' -MessageArgs @($AuditFile)
    Write-Log $msg -Level Warn
    exit 0
}

# Verify audit chain integrity
$chainOk = Test-AuditChain

if (-not $chainOk) {
    $msg = Get-LocaleMessage -Key 'gsync.step.auditChainBroken' -MessageArgs @($AuditFile)
    Write-Log $msg -Level Error
    exit 0
}

$entries = Read-AuditEntries -Limit 100
$msg = Get-LocaleMessage -Key 'gsync.step.auditValid' -MessageArgs @($entries.Count, $AuditFile)
Write-Log $msg -Level Info
exit 0
