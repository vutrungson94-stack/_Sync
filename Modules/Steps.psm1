#Requires -Version 5.1
Set-StrictMode -Version 1.0

# Steps.psm1 — opt-in post/pre pipeline extension point.
#
# A step is a .ps1 file that declares exactly one parameter:
#     param([hashtable]$Context)
# with Context = @{ Phase; Project; ConfigPath; DryRun; Config }.
# Steps are declared in config `steps.paths` (absolute, or relative to the tool
# root), ordered by that array, and gated by `steps.enabled` + `steps.phase`.
# A step failure is reported; it never corrupts the git pipeline and never
# turns a green sync red unless the operator explicitly opts into that.

function Get-SyncSteps {
    [CmdletBinding()]
    [OutputType([PSCustomObject[]])]
    param(
        $Config = $null,
        [ValidateSet('pre-commit', 'post-sync')][string]$Phase = 'post-sync',
        [string]$Root = ''
    )
    if (-not $Config -or -not $Config.steps -or -not $Config.steps.enabled) { return @() }
    if ($Config.steps.phase -and [string]$Config.steps.phase -ne $Phase) { return @() }
    if (-not $Root) { $Root = Split-Path -Parent $PSScriptRoot }

    $steps = @()
    foreach ($entry in @($Config.steps.paths)) {
        $path = [string]$entry
        if (-not [System.IO.Path]::IsPathRooted($path)) { $path = Join-Path $Root $path }
        if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { continue }
        # Contract check: a script that does not accept [hashtable]$Context is
        # not a step. The legacy standalone Steps/sync-multi-repo.ps1 has its
        # own CLI and is deliberately not auto-executed by this runner.
        $head = (Get-Content -LiteralPath $path -TotalCount 12 -ErrorAction SilentlyContinue) -join "`n"
        if ($head -notmatch '\[hashtable\]\s*\$Context') { continue }
        $steps += [PSCustomObject]@{
            Name = [System.IO.Path]::GetFileNameWithoutExtension($path)
            Path = $path
            Phase = $Phase
        }
    }
    return @($steps)
}

function Invoke-SyncSteps {
    [CmdletBinding()]
    [OutputType([PSCustomObject[]])]
    param(
        $Config = $null,
        [ValidateSet('pre-commit', 'post-sync')][string]$Phase = 'post-sync',
        [string]$Project = '',
        [string]$ConfigPath = '',
        [switch]$DryRun,
        [string]$Root = ''
    )
    $results = @()
    foreach ($step in @(Get-SyncSteps -Config $Config -Phase $Phase -Root $Root)) {
        $context = @{
            Phase      = $Phase
            Project    = $Project
            ConfigPath = $ConfigPath
            DryRun     = [bool]$DryRun
            Config     = $Config
        }
        $status = 'ok'
        $message = ''
        $stepStart = Get-Date
        try {
            $null = & $step.Path $context
            $message = Get-LocaleMessage -Key 'gsync.msg.steps.executed' -MessageArgs @($step.Name)
        } catch {
            $status = 'error'
            $message = Get-LocaleMessage -Key 'gsync.msg.steps.failed' -MessageArgs @($step.Name, $_.Exception.Message)
        }
        $stepEnd = Get-Date
        $stepDuration = [math]::Round(($stepEnd - $stepStart).TotalSeconds, 3)
        # Emit per-step duration metric
        if (Get-Command Set-MetricGauge -ErrorAction SilentlyContinue) {
            try { Set-MetricGauge -Name "gsync_step_$($step.Name)_duration_seconds" -Value $stepDuration -Labels @{ phase = $Phase } | Out-Null } catch { }
        }
        if (Get-Command Add-SyncMetric -ErrorAction SilentlyContinue) {
            try { Add-SyncMetric -Name 'gsync_step_total' -Value 1 -Labels @{ phase = $Phase; status = $status } | Out-Null } catch { }
        }
        if ($status -eq 'error') {
            Write-Log $message -Level Warn
        } else {
            Write-Log $message -Level Info
        }
        $results += [PSCustomObject]@{ Name = $step.Name; Phase = $Phase; Status = $status; Message = $message; DurationSec = $stepDuration }
    }
    return @($results)
}

Export-ModuleMember -Function @('Get-SyncSteps', 'Invoke-SyncSteps')
