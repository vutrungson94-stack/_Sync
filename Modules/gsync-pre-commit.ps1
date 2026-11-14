#Requires -Version 5.1
param($Config)

# The shared bootstrap makes the logger and the locale resolver available.
. (Join-Path $PSScriptRoot 'ModuleBootstrap.ps1')
Set-StrictMode -Version 1.0
$script:EmDash = if ($PSVersionTable.PSVersion -ge [Version]'5.1') { [char]0x2014 } else { '-' }

# Smart staging and the canonical secret gate live in AutoCommit. Importing them
# here removes the second, drifted copy of both rules that used to live in this
# hook.
if (-not (Get-Command Get-SmartAutoStageChanges -ErrorAction SilentlyContinue)) {
    $autoPath = Join-Path $PSScriptRoot 'AutoCommit.psm1'
    if (Test-Path -LiteralPath $autoPath) { Import-Module $autoPath -Force -Global -DisableNameChecking -ErrorAction SilentlyContinue }
}

# Pre-commit hook: validate commit before allowing it (Non-Interactive Auto-Smart)
Write-Debug (Get-LocaleMessage -Key 'gsync.msg.hook.preCommitStarted')

# --- Auto Smart Commit Integration ---
if ($Config.autoCommit -and $Config.autoCommit.enabled) {
    # Step 1: Smart auto-staging (single owner: AutoCommit.Get-SmartAutoStageChanges)
    if ($Config.autoCommit.smartStaging) {
        $staged = @(& git diff --cached --name-only)
        if ($staged.Count -gt 0) {
            $smartFiles = @(Get-SmartAutoStageChanges -StagedFiles $staged -AutoConfig $Config.autoCommit)
            # Unstage all, then re-stage only the files the shared rules accept.
            & git reset HEAD $staged 2>$null
            foreach ($file in $smartFiles) { & git add $file 2>$null }
        }
    }
    
    # Step 2: Smart secret blocking (single owner: AutoCommit.Test-SmartSecretBlocking)
    if ($Config.security -and $Config.security.enabled -and $Config.security.blockOnMatch) {
        $blocked = @(Test-SmartSecretBlocking -SecurityConfig $Config.security)
        
        if ($blocked.Count -gt 0) {
            Write-Warning (Get-LocaleMessage -Key 'gsync.msg.hook.autoBlock' -MessageArgs @($($blocked.Count)))
            $blocked | ForEach-Object { Write-Warning "  - $_ " }
              if (Get-Command Send-SyncNotification -ErrorAction SilentlyContinue) {
                  Send-SyncNotification -Config $Config -Status "blocked" -Message "Sensitive files detected" | Out-Null
              }
            
            # Emit security event
            if (Get-Command Send-BuildEvent -ErrorAction SilentlyContinue) {
                Send-BuildEvent -Name 'gsync.security.secret-detected' -Data @{
                    blockedFiles = $blocked
                    count = $blocked.Count
                    timestamp = (Get-Date).ToString('o')
                }
            }
            return $false
        }
    }
}

# --- Backward Compatible Legacy Checks ---
# 3. Junk cleanup if enabled (legacy)
if ($Config.junkCleanup -and $Config.junkCleanup.enabled) {
    $patterns = $Config.junkCleanup.patterns
    if ($patterns) {
        $staged = & git diff --cached --name-only
        foreach ($file in $staged) {
            foreach ($pattern in $patterns) {
                if ($file -like $pattern) {
                    Write-Warning (Get-LocaleMessage -Key 'gsync.msg.hook.stagedJunk' -MessageArgs @($file))
                    if ($Config.junkCleanup.confirmBeforeDelete) {
                        return $false
                    }
                }
            }
        }
    }
}

# 4. Secret scan if enabled (legacy) — same canonical catalog as Step 2
if ($Config.secretScan -and $Config.secretScan.enabled) {
    $staged = @(git diff --cached --name-only)
    if (Get-Command Get-SyncSecretPatternCatalog -ErrorAction SilentlyContinue) {
        $legacyPatterns = @(Get-SyncSecretPatternCatalog)
    } else {
        $legacyPatterns = @('(?i)(sk-or-v1-|ghp_|gho_|ghu_|ghs_|ghr_|npm_[a-z0-9]{36}|token.*=.*[A-Za-z0-9]{20,})')
    }
    $legacyBlocked = $false
    if (Get-Command Invoke-SyncSecretScan -ErrorAction SilentlyContinue) {
        $legacyBlocked = @((Invoke-SyncSecretScan -Files $staged -Patterns $legacyPatterns) | Select-Object -ExpandProperty File -Unique)
    } else {
        foreach ($file in $staged) {
            if (Test-Path $file) {
                $content = Get-Content $file -Raw -ErrorAction SilentlyContinue
                foreach ($lp in $legacyPatterns) {
                    if ($content -match $lp) { $legacyBlocked = @($file); break }
                }
                if ($legacyBlocked) { break }
            }
        }
    }
    foreach ($file in @($legacyBlocked)) {
        Write-Warning (Get-LocaleMessage -Key 'gsync.msg.hook.secretDetected' -MessageArgs @($file))
        return $false
    }
}

# Emit event for commit preparation
if (Get-Command Send-BuildEvent -ErrorAction SilentlyContinue) {
    $stagedFiles = & git diff --cached --name-only
    Send-BuildEvent -Name 'gsync.commit.started' -Data @{
        stagedFiles = ($stagedFiles | Measure-Object).Count
        timestamp = (Get-Date).ToString('o')
    }
}

Write-Debug (Get-LocaleMessage -Key 'gsync.msg.hook.preCommitPassed')
return $true
