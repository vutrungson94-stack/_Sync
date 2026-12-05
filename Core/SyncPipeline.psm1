#Requires -Version 5.1
Set-StrictMode -Version 1.0

$script:SyncPipelinePhases = @('pre-sync', 'post-fetch', 'pre-commit', 'post-commit', 'pre-push', 'post-push')
$script:SyncPipelineHandlers = @{}

function Register-SyncPipelineHandler {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Phase,
        [Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory)][scriptblock]$Handler
    )
    if ([string]::IsNullOrWhiteSpace($Phase)) { throw 'Phase is required.' }
    $key = [string]$Phase
    if (-not $script:SyncPipelineHandlers.ContainsKey($key)) { $script:SyncPipelineHandlers[$key] = @() }
    $script:SyncPipelineHandlers[$key] += [PSCustomObject]@{ Name = $Name; Handler = $Handler }
}

function Get-SyncPipelineHandlers {
    [CmdletBinding()]
    [OutputType([PSCustomObject[]])]
    param([Parameter(Mandatory)][string]$Phase)
    if ([string]::IsNullOrWhiteSpace($Phase)) { throw 'Phase is required.' }
    $key = [string]$Phase
    if (-not $script:SyncPipelineHandlers.ContainsKey($key)) { return @() }
    return @($script:SyncPipelineHandlers[$key])
}

function Invoke-SyncPipelinePhase {
    [CmdletBinding()]
    [OutputType([PSCustomObject[]])]
    param(
        [Parameter(Mandatory)][string]$Phase,
        [hashtable]$Context = @{}
    )
    if ([string]::IsNullOrWhiteSpace($Phase)) { throw 'Phase is required.' }
    $results = @()
    foreach ($entry in @(Get-SyncPipelineHandlers -Phase $Phase)) {
        $status = 'ok'
        $message = ''
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        try {
            $null = & $entry.Handler $Context
        }
        catch {
            $status = 'error'
            $message = $_.Exception.Message
        }
        $sw.Stop()
        $results += [PSCustomObject]@{
            Name        = $entry.Name
            Phase       = $Phase
            Status      = $status
            Message     = $message
            DurationSec = [math]::Round($sw.Elapsed.TotalSeconds, 3)
        }
    }
    return @($results)
}

function Get-SyncPipelinePhases {
    [CmdletBinding()]
    [OutputType([string[]])]
    param()
    $phases = @($script:SyncPipelinePhases)
    foreach ($key in @($script:SyncPipelineHandlers.Keys)) { $phases += [string]$key }
    return @($phases | Select-Object -Unique)
}

function Clear-SyncPipelineHandlers {
    param([string]$Phase = '')
    if ($Phase) {
        if ($script:SyncPipelineHandlers.ContainsKey($Phase)) { $script:SyncPipelineHandlers[$Phase] = @() }
    }
    else {
        $script:SyncPipelineHandlers = @{}
    }
}

Export-ModuleMember -Function @('Register-SyncPipelineHandler', 'Get-SyncPipelineHandlers', 'Invoke-SyncPipelinePhase', 'Get-SyncPipelinePhases', 'Clear-SyncPipelineHandlers')