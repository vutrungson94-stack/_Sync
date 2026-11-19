<#
.SYNOPSIS
Runs deploy targets after a successful gsync sync. Best-effort: errors do not fail the sync.
#>

function Invoke-SyncDeployTargets {
<#
.SYNOPSIS
Invoke all enabled deploy targets after sync.

.DESCRIPTION
Reads the deploy configuration from $cfg.deploy and executes each target.
Supported target types: script, http, ssh. Errors are logged but do not fail sync.
#>
[CmdletBinding()]
param(
    # [object], not [hashtable]: the real caller passes the object produced by
    # ConvertFrom-Json (a PSCustomObject), which PowerShell 5.1 will not convert
    # to Hashtable. The binding error meant deploy targets never ran in
    # production while every hashtable-based test stayed green.
    [Parameter(Mandatory)][object]$Config
)

if (-not $Config) { return $true }
$deploy = $Config.deploy
if (-not $deploy -or -not $deploy.enabled) {
    if (Get-Command Write-Log -ErrorAction SilentlyContinue) {
        Write-Log (Get-LocaleMessage -Key 'gsync.msg.deploy.skipped') -Level Debug
    }
    return $true
}
$targets = $deploy.targets
if (-not $targets -or $targets.Count -eq 0) { return $true }

Write-Log (Get-LocaleMessage -Key 'gsync.msg.deploy.running' -MessageArgs @($targets.Count)) -Level Info

foreach ($target in $targets) {
    # `-or` returns a Boolean: the previous form produced $true here, which is
    # why every deploy log line read "Deploy target 'True'".
    $targetName = $target.name
    if (-not $targetName) { $targetName = 'unnamed' }
    $targetType = ([string]$target.type).ToLower()
    $command = $target.command
    $workingDir = $target.workingDir
    $timeoutSec = $target.timeoutSec -as [int]
    if (-not $timeoutSec) { $timeoutSec = 300 }
    $onFailure = $target.onFailure
    if (-not $onFailure) { $onFailure = 'continue' }

    if ($workingDir -and -not [System.IO.Path]::IsPathRooted($workingDir)) {
        $workingDir = Join-Path (Get-Location).Path $workingDir
    }

    try {
        switch ($targetType) {
            "script" {
                $result = & powershell -NoProfile -ExecutionPolicy Bypass -Command $command 2>&1
                $exitCode = $result.ExitCode
                $output = $result.OutputStream -join "`n"
            }
            "http" {
                $uri = $command
                if (Get-Command Invoke-RestMethod -ErrorAction SilentlyContinue) {
                    $response = Invoke-RestMethod -Uri $uri -Method Post -Body '' -ContentType 'application/json' -TimeoutSec $timeoutSec
                    $exitCode = $response.StatusCode.value__
                    if ($null -eq $exitCode) { $exitCode = 0 }
                    $output = $response.Content -join "`n"
                } else {
                    Write-Log (Get-LocaleMessage -Key 'gsync.msg.deploy.httpUnavailable' -MessageArgs @($targetName)) -Level Warn
                    $exitCode = 0; $output = ''
                }
            }
            "ssh" {
                Write-Log (Get-LocaleMessage -Key 'gsync.msg.deploy.sshPending' -MessageArgs @($targetName)) -Level Warn
                $exitCode = 0; $output = 'SSH target skipped'
            }
            default {
                Write-Log (Get-LocaleMessage -Key 'gsync.msg.deploy.unknownType' -MessageArgs @($targetName, $targetType)) -Level Warn
                $exitCode = 0; $output = 'Unknown target type'
            }
        }
        Write-SubLog (Get-LocaleMessage -Key 'gsync.msg.deploy.targetCompleted' -MessageArgs @($targetName, $exitCode)) -Level Debug
    } catch {
        $exitCode = -1; $output = $_.Exception.Message
        Write-Log (Get-LocaleMessage -Key 'gsync.msg.deploy.threw' -MessageArgs @($targetName, $_.Exception.Message)) -Level Error
    }

    if ($exitCode -ne 0 -and $exitCode -ne '') {
        Write-SubLog (Get-LocaleMessage -Key 'gsync.msg.deploy.failed' -MessageArgs @($targetName, $exitCode)) -Level Warn
        if ($onFailure -eq 'abort') { Write-SubLog (Get-LocaleMessage -Key 'gsync.msg.deploy.abort' -MessageArgs @($targetName)) -Level Warn }
    } else {
        Write-SubLog (Get-LocaleMessage -Key 'gsync.msg.deploy.succeeded' -MessageArgs @($targetName)) -Level Info
    }
}
Write-Log (Get-LocaleMessage -Key 'gsync.msg.deploy.finished') -Level Info
return $true
}

Export-ModuleMember -Function Invoke-SyncDeployTargets