#Requires -Version 5.1
# Steps/sync-security-scan.ps1 - Sync step: security scan before/after sync runs.
#
# Runs during the post-sync phase. Scans production text files for secret
# patterns (passwords, API keys, tokens) so no secret-bearing file escapes
# detection. Best-effort: a failed scan logs a warning but does not fail the sync.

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
    $msg = Get-LocaleMessage -Key 'gsync.msg.steps.failed' -MessageArgs @('sync-security-scan: config not found')
    Write-Log $msg -Level Warn
    exit 0
}
try {
    $cfg = Get-Content -LiteralPath $configFull -Raw -Encoding UTF8 | ConvertFrom-Json
    if (-not $cfg) {
        $msg = Get-LocaleMessage -Key 'gsync.msg.steps.failed' -MessageArgs @('sync-security-scan: config empty')
        Write-Log $msg -Level Warn
        exit 0
    }
} catch {
    $msg = Get-LocaleMessage -Key 'gsync.msg.steps.failed' -MessageArgs @('sync-security-scan: config parse failed')
    Write-Log $msg -Level Warn
    exit 0
}

# 2. Security module must be importable for secret scanning
$secModule = Join-Path (Join-Path $syncRoot 'Modules') 'Security.psm1'
if (-not (Test-Path -LiteralPath $secModule -PathType Leaf)) {
    $msg = Get-LocaleMessage -Key 'gsync.msg.steps.failed' -MessageArgs @('sync-security-scan: Security.psm1 missing')
    Write-Log $msg -Level Warn
    exit 0
}

# 3. Scan production text files for secrets (best-effort)
try {
    Import-Module $secModule -Force -DisableNameChecking -ErrorAction Stop
    $patterns = @()
    if ($cfg -and $cfg.security -and $cfg.security.secretPatterns) {
        $patterns = @($cfg.security.secretPatterns)
    }
    if ($patterns.Count -eq 0) {
        $patterns = @('(?i)(password\s*[=:]\s*\S+)', '(?i)(token\s*[=:]\s*\S+)')
    }
    $findings = @()
    Get-ChildItem -LiteralPath $syncRoot -File -Recurse -ErrorAction SilentlyContinue | Where-Object {
        $_.Extension -in @('.ps1', '.psm1', '.js', '.ts', '.py', '.json', '.md', '.yaml', '.yml')
    } | ForEach-Object {
        $content = Get-Content -LiteralPath $_.FullName -Raw -ErrorAction SilentlyContinue
        foreach ($pat in $patterns) {
            if ($content -match $pat) {
                $findings += $_.FullName
                break
            }
        }
    }
    if ($findings.Count -gt 0) {
        $msg = Get-LocaleMessage -Key 'gsync.msg.steps.failed' -MessageArgs @("sync-security-scan: $($findings.Count) file(s) with possible secrets")
        Write-Log $msg -Level Warn
    } else {
        $msg = Get-LocaleMessage -Key 'gsync.msg.steps.executed' -MessageArgs @('sync-security-scan')
        Write-Log $msg -Level Info
    }
} catch {
    $msg = Get-LocaleMessage -Key 'gsync.msg.steps.failed' -MessageArgs @("sync-security-scan: $($_.Exception.Message)")
    Write-Log $msg -Level Warn
}
exit 0