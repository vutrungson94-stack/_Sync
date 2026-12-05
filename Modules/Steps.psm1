#Requires -Version 5.1
Set-StrictMode -Version 1.0

# Steps.psm1 - opt-in pipeline extension point.
#
# A step is a .ps1 file that declares one of two contracts:
#   Context : param([hashtable]$Context)
#             Context = @{ Phase; Project; ConfigPath; DryRun; Config; Root }
#   Root    : param([Parameter(Mandatory)][string]$Root, [string]$ConfigPath = ...)
#             (the contract used by the shipped Steps/*.ps1 files)
#
# Steps are declared in config `steps.paths`. An entry is either a path string
# or an object @{ path = '...'; phase = 'pre-sync'; failOnError = $true }.
# The phase defaults to `steps.phase` (or 'post-sync'). A step failure is
# reported; it never corrupts the git pipeline and never turns a green sync red
# unless the operator opts in with `steps.failOnError = true`.

$script:StepPhases = @('pre-sync', 'pre-commit', 'post-sync', 'post-commit', 'pre-push', 'post-push')

function Get-SyncStepPhases {
    [CmdletBinding()]
    [OutputType([string[]])]
    param()
    return @($script:StepPhases)
}

function Get-SyncScriptParameterNames {
    <#
    .SYNOPSIS
        Returns the parameter names declared by a script, via the PowerShell AST.
    .DESCRIPTION
        The old contract check read the first 12 lines and matched a regex. That
        silently skipped every shipped step (they declare [string]$Root) and any
        step whose param block moved below line 12. The AST is the honest judge.
    #>
    [CmdletBinding()]
    [OutputType([string[]])]
    param([Parameter(Mandatory)][string]$Path)

    $names = @()
    try {
        $tokens = $null
        $errors = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile($Path, [ref]$tokens, [ref]$errors)
        if ($null -ne $ast) {
            $paramBlock = $ast.Find({ param($n) $n -is [System.Management.Automation.Language.ParamBlockAst] }, $true)
            if ($null -ne $paramBlock) {
                foreach ($p in @($paramBlock.Parameters)) {
                    if ($p -and $p.Name -and $p.Name.VariablePath) { $names += [string]$p.Name.VariablePath.UserPath }
                }
            }
        }
    }
    catch { }
    return @($names | Select-Object -Unique)
}

function Get-SyncStepInfo {
    <#
    .SYNOPSIS
        Normalizes one `steps.paths` entry and validates its contract.
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        $Entry,
        [string]$DefaultPhase = 'post-sync',
        [string]$Root = ''
    )

    $path = ''
    $phase = $DefaultPhase
    $failOnError = $false

    if ($Entry -is [string]) {
        $path = [string]$Entry
    }
    elseif ($Entry -is [System.Collections.IDictionary]) {
        foreach ($k in @($Entry.Keys)) {
            $key = [string]$k
            if ($key -eq 'path' -or $key -eq 'Path') { $path = [string]$Entry[$k] }
            if ($key -eq 'phase' -or $key -eq 'Phase') { $phase = [string]$Entry[$k] }
            if ($key -eq 'failOnError' -or $key -eq 'FailOnError') { $failOnError = [bool]$Entry[$k] }
        }
    }
    elseif ($Entry) {
        $props = @($Entry.PSObject.Properties)
        foreach ($p in $props) {
            if ($p.Name -eq 'path' -or $p.Name -eq 'Path') { $path = [string]$p.Value }
            if ($p.Name -eq 'phase' -or $p.Name -eq 'Phase') { $phase = [string]$p.Value }
            if ($p.Name -eq 'failOnError' -or $p.Name -eq 'FailOnError') { $failOnError = [bool]$p.Value }
        }
    }

    if ([string]::IsNullOrWhiteSpace($path)) { return $null }
    if (-not [System.IO.Path]::IsPathRooted($path)) {
        if ([string]::IsNullOrWhiteSpace($Root)) { $Root = Split-Path -Parent $PSScriptRoot }
        $path = Join-Path $Root $path
    }
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { return $null }
    if ([string]::IsNullOrWhiteSpace($phase)) { $phase = 'post-sync' }

    $paramNames = @(Get-SyncScriptParameterNames -Path $path)
    $contract = $null
    if ($paramNames -contains 'Context') { $contract = 'Context' }
    elseif ($paramNames -contains 'Root') { $contract = 'Root' }
    if (-not $contract) { return $null }

    return [PSCustomObject]@{
        Name        = [System.IO.Path]::GetFileNameWithoutExtension($path)
        Path        = $path
        Phase       = $phase
        FailOnError = $failOnError
        Contract    = $contract
        ParamNames  = $paramNames
    }
}

function Get-SyncSteps {
    [CmdletBinding()]
    [OutputType([PSCustomObject[]])]
    param(
        $Config = $null,
        [string]$Phase = 'post-sync',
        [string]$Root = ''
    )
    if ([string]::IsNullOrWhiteSpace($Phase)) { $Phase = 'post-sync' }
    if (-not $Config -or -not $Config.steps -or -not $Config.steps.enabled) { return @() }
    if (-not $Root) { $Root = Split-Path -Parent $PSScriptRoot }

    $defaultPhase = 'post-sync'
    if ($Config.steps.PSObject.Properties.Name -contains 'phase' -and $Config.steps.phase) {
        $defaultPhase = [string]$Config.steps.phase
    }

    $steps = @()
    foreach ($entry in @($Config.steps.paths)) {
        $info = Get-SyncStepInfo -Entry $entry -DefaultPhase $defaultPhase -Root $Root
        if ($null -eq $info) { continue }
        if ($info.Phase -ne $Phase) { continue }
        $steps += $info
    }
    return @($steps)
}

function Invoke-SyncSteps {
    [CmdletBinding()]
    [OutputType([PSCustomObject[]])]
    param(
        $Config = $null,
        [string]$Phase = 'post-sync',
        [string]$Project = '',
        [string]$ConfigPath = '',
        [switch]$DryRun,
        [string]$Root = ''
    )
    if ([string]::IsNullOrWhiteSpace($Phase)) { $Phase = 'post-sync' }
    if (-not $Root) { $Root = Split-Path -Parent $PSScriptRoot }

    $results = @()
    $context = @{
        Phase      = $Phase
        Project    = $Project
        ConfigPath = $ConfigPath
        DryRun     = [bool]$DryRun
        Config     = $Config
        Root       = $Root
    }

    foreach ($step in @(Get-SyncSteps -Config $Config -Phase $Phase -Root $Root)) {
        $args = @{}
        foreach ($pname in @($step.ParamNames)) {
            switch ($pname) {
                'Context'    { $args['Context'] = $context }
                'Root'       { $args['Root'] = $Root }
                'ConfigPath' { $args['ConfigPath'] = $ConfigPath }
                'DryRun'     { $args['DryRun'] = [bool]$DryRun }
                'Project'    { $args['Project'] = $Project }
                'Config'     { $args['Config'] = $Config }
            }
        }

        $status = 'ok'
        $message = ''
        $stepStart = Get-Date
        try {
            $null = & $step.Path @args
            $message = Get-LocaleMessage -Key 'gsync.msg.steps.executed' -MessageArgs @($step.Name)
        }
        catch {
            $status = 'error'
            $message = Get-LocaleMessage -Key 'gsync.msg.steps.failed' -MessageArgs @($step.Name, $_.Exception.Message)
        }
        $stepEnd = Get-Date
        $stepDuration = [math]::Round(($stepEnd - $stepStart).TotalSeconds, 3)
        if (Get-Command Set-MetricGauge -ErrorAction SilentlyContinue) {
            try { Set-MetricGauge -Name "gsync_step_$($step.Name)_duration_seconds" -Value $stepDuration -Labels @{ phase = $Phase } | Out-Null } catch { }
        }
        if (Get-Command Add-SyncMetric -ErrorAction SilentlyContinue) {
            try { Add-SyncMetric -Name 'gsync_step_total' -Value 1 -Labels @{ phase = $Phase; status = $status } | Out-Null } catch { }
        }
        if ($status -eq 'error') {
            Write-Log $message -Level Warn
        }
        else {
            Write-Log $message -Level Info
        }
        $results += [PSCustomObject]@{
            Name        = $step.Name
            Phase       = $Phase
            Status      = $status
            Message     = $message
            DurationSec = $stepDuration
            FailOnError = [bool]$step.FailOnError
        }
    }

    $script:LastSyncStepFailures = @($results | Where-Object { $_.Status -eq 'error' })
    return @($results)
}

Export-ModuleMember -Function @('Get-SyncSteps', 'Invoke-SyncSteps', 'Get-SyncStepInfo', 'Get-SyncScriptParameterNames', 'Get-SyncStepPhases')