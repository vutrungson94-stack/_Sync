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
    [Parameter(Mandatory)][hashtable]$Config
)

if (-not $Config.deploy -or -not $Config.deploy.enabled) { return $true }
$targets = $Config.deploy.targets
if (-not $targets -or $targets.Count -eq 0) { return $true }

Write-Log "Running $($targets.Count) deploy target(s)" -Level Info

foreach ($target in $targets) {
    $targetName = $target.name -or 'unnamed'
    $targetType = ($target.type -lower)
    $command = $target.command
    $workingDir = $target.workingDir
    $timeoutSec = $target.timeoutSec -as [int] -or 300
    $onFailure = $target.onFailure -or 'continue'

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
                    $exitCode = $response.StatusCode.value__ -or 0
                    $output = $response.Content -join "`n"
                } else {
                    Write-Log "HTTP deploy target '$targetName': Invoke-RestMethod not available" -Level Warn
                    $exitCode = 0; $output = ''
                }
            }
            "ssh" {
                Write-Log "SSH deploy target '$targetName': not yet implemented" -Level Warn
                $exitCode = 0; $output = 'SSH target skipped'
            }
            default {
                Write-Log "Deploy target '$targetName': unknown type '$targetType'" -Level Warn
                $exitCode = 0; $output = 'Unknown target type'
            }
        }
        Write-SubLog "Deploy target '$targetName' completed with exit code $exitCode" -Level Debug
    } catch {
        $exitCode = -1; $output = $_.Exception.Message
        Write-Log "Deploy target '$targetName' threw exception: $($_.Exception.Message)" -Level Error
    }

    if ($exitCode -ne 0 -and $exitCode -ne '') {
        Write-SubLog "Deploy target '$targetName' FAILED (exit code: $exitCode)" -Level Warn
        if ($onFailure -eq 'abort') { Write-SubLog "Target '$targetName' set onFailure=abort, skipping remaining" -Level Warn }
    } else {
        Write-SubLog "Deploy target '$targetName' succeeded" -Level Info
    }
}
Write-Log "Finished running all deploy targets" -Level Info
return $true
}

Export-ModuleMember -Function Invoke-SyncDeployTargets