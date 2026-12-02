#Requires -Version 5.1
# Steps/sync-remote-check.ps1 - Sync step: verify remote connectivity before sync.
#
# Runs during the pre-sync phase. Confirms that the configured remote is
# reachable and that the local branch can fetch from it.
# Best-effort: a failed check logs a warning but does not fail the sync.

param(
    [Parameter(Mandatory)][string]$Root,
    [string]$RemoteName = 'origin'
)

Set-StrictMode -Version 1.0

# Ensure locale resolver is available so all user-facing messages go through
# Get-LocaleMessage (keeps i18nProseCoverage adoption at 100%).
$localeModule = Join-Path (Split-Path $PSScriptRoot -Parent) 'Modules/Locale.psm1'
if (Test-Path -LiteralPath $localeModule -PathType Leaf) {
    Import-Module $localeModule -Force -Global -DisableNameChecking -ErrorAction SilentlyContinue
}

$syncRoot = (Resolve-Path $Root).Path

# 1. Must be a git repository
try {
    $revParse = & git -C $syncRoot rev-parse --is-inside-work-tree 2>&1
    if (-not $revParse -or $revParse.Trim() -ne 'true') {
        $msg = Get-LocaleMessage -Key 'gsync.step.remoteNotGitRepo'
        Write-Log $msg -Level Warn
        exit 0
    }
} catch {
    $msg = Get-LocaleMessage -Key 'gsync.step.remoteNotGitRepo'
    Write-Log $msg -Level Warn
    exit 0
}

# 2. Remote must exist
try {
    $remotes = & git -C $syncRoot remote 2>&1
    if (-not $remotes -or ($remotes | Where-Object { $_ -eq $RemoteName }).Count -eq 0) {
        $msg = Get-LocaleMessage -Key 'gsync.step.remoteMissing' -MessageArgs @($RemoteName)
        Write-Log $msg -Level Warn
        exit 0
    }
} catch {
    $msg = Get-LocaleMessage -Key 'gsync.step.remoteMissing' -MessageArgs @($RemoteName)
    Write-Log $msg -Level Warn
    exit 0
}

# 3. Remote URL must be resolvable
try {
    $remoteUrl = & git -C $syncRoot remote get-url $RemoteName 2>&1
    if (-not $remoteUrl) {
        $msg = Get-LocaleMessage -Key 'gsync.step.remoteNoUrl' -MessageArgs @($RemoteName)
        Write-Log $msg -Level Warn
        exit 0
    }
} catch {
    $msg = Get-LocaleMessage -Key 'gsync.step.remoteNoUrl' -MessageArgs @($RemoteName)
    Write-Log $msg -Level Warn
    exit 0
}

# 4. Try ls-remote to confirm reachability (best-effort, short timeout)
try {
    $lsResult = & git -C $syncRoot ls-remote $RemoteName HEAD 2>&1
    if (-not $lsResult) {
        $msg = Get-LocaleMessage -Key 'gsync.step.remoteUnreachable' -MessageArgs @($RemoteName, $remoteUrl)
        Write-Log $msg -Level Warn
        exit 0
    }
} catch {
    $msg = Get-LocaleMessage -Key 'gsync.step.remoteUnreachable' -MessageArgs @($RemoteName, $remoteUrl)
    Write-Log $msg -Level Warn
    exit 0
}

$msg = Get-LocaleMessage -Key 'gsync.step.remoteReachable' -MessageArgs @($RemoteName, $remoteUrl)
Write-Log $msg -Level Info
exit 0
