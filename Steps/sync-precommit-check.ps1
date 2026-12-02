#Requires -Version 5.1
# Steps/sync-precommit-check.ps1 - Sync step: pre-commit validation.
#
# Runs during the pre-commit phase. Verifies that staged changes pass basic
# hygiene checks before the commit is created: no large files, no obvious
# secrets, no unresolved merge markers.
# Best-effort: a failed check logs a warning but does not fail the sync.

param(
    [Parameter(Mandatory)][hashtable]$Context
)

Set-StrictMode -Version 1.0

# Ensure locale resolver is available so all user-facing messages go through
# Get-LocaleMessage (keeps i18nProseCoverage adoption at 100%).
$localeModule = Join-Path (Split-Path $PSScriptRoot -Parent) 'Modules/Locale.psm1'
if (Test-Path -LiteralPath $localeModule -PathType Leaf) {
    Import-Module $localeModule -Force -Global -DisableNameChecking -ErrorAction SilentlyContinue
}

$syncRoot = (Resolve-Path $Context.Project).Path
$maxSizeMB = if ($Context.Config.PSObject.Properties.Name -contains 'precommit' -and $Context.Config.precommit.maxFileSizeMB) { [int]$Context.Config.precommit.maxFileSizeMB } else { 50 }
$maxSizeBytes = $maxSizeMB * 1MB

# Get staged files
try {
    $staged = & git -C $syncRoot diff --cached --name-only 2>&1
    if (-not $staged) {
        $msg = Get-LocaleMessage -Key 'gsync.step.precommitNoStaged'
        Write-Log $msg -Level Info
        exit 0
    }
} catch {
    $msg = Get-LocaleMessage -Key 'gsync.step.precommitGitFailed' -MessageArgs @($_.Exception.Message)
    Write-Log $msg -Level Warn
    exit 0
}

$failures = @()
foreach ($file in @($staged)) {
    $fullPath = Join-Path $syncRoot $file
    if (-not (Test-Path -LiteralPath $fullPath -PathType Leaf)) { continue }

    # 1. File size check
    $len = (Get-Item -LiteralPath $fullPath).Length
    if ($len -gt $maxSizeBytes) {
        $failures += [PSCustomObject]@{ File = $file; Reason = ('File too large: {0} MB' -f ([math]::Round($len / 1MB, 2))) }
        continue
    }

    # 2. Secret scan (best-effort patterns)
    $content = Get-Content -LiteralPath $fullPath -Raw -ErrorAction SilentlyContinue
    if ($content) {
        $secretPatterns = @('password', 'secret', 'apikey', 'api_key', 'privatekey', 'private_key', 'PRIVATE KEY')
        foreach ($pat in $secretPatterns) {
            if ($content -match $pat) {
                $failures += [PSCustomObject]@{ File = $file; Reason = ('Possible secret pattern: ' + $pat) }
                break
            }
        }
    }

    # 3. Unresolved merge markers
    if ($content -match '^(<<<<<<<|=======|>>>>>>>)') {
        $failures += [PSCustomObject]@{ File = $file; Reason = 'Unresolved merge conflict markers' }
    }
}

if ($failures.Count -gt 0) {
    foreach ($f in $failures) {
        Write-Log (Get-LocaleMessage -Key 'gsync.step.precommitFail' -MessageArgs @($f.File, $f.Reason)) -Level Warn
    }
    exit 0
}

$msg = Get-LocaleMessage -Key 'gsync.step.precommitOk'
Write-Log $msg -Level Info
exit 0
