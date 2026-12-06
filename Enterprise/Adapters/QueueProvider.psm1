#Requires -Version 5.1
Set-StrictMode -Version 1.0

function New-SyncQueue {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Path)
    $dir = Split-Path -Parent $Path
    if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    if (-not (Test-Path -LiteralPath $Path)) { Set-Content -LiteralPath $Path -Value '[]' -Encoding utf8 }
}

function Get-SyncQueueJobs {
    [CmdletBinding()]
    [OutputType([object[]])]
    param([Parameter(Mandatory)][string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { return @() }
    $raw = Get-Content -LiteralPath $Path -Raw
    if ([string]::IsNullOrWhiteSpace($raw)) { return @() }
    return @($raw | ConvertFrom-Json)
}

function Add-SyncQueueJob {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][string]$Name,
        $Payload = $null
    )
    $jobs = @(Get-SyncQueueJobs -Path $Path)
    $job = [pscustomobject]@{
        Id        = [guid]::NewGuid().ToString('N')
        Name      = $Name
        Payload   = $Payload
        Status    = 'pending'
        CreatedAt = (Get-Date).ToString('o')
        Error     = ''
    }
    $jobs += $job
    $jobs | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $Path -Encoding utf8
    return $job
}

function Remove-SyncQueueJob {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][string]$Id
    )
    $jobs = @(Get-SyncQueueJobs -Path $Path | Where-Object { $_.Id -ne $Id })
    $json = if ($jobs.Count -eq 0) { '[]' } else { [string]($jobs | ConvertTo-Json -Depth 8) }
    Set-Content -LiteralPath $Path -Value $json -Encoding utf8
}

function Invoke-SyncQueue {
    [CmdletBinding()]
    [OutputType([object[]])]
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][scriptblock]$Handler
    )
    $results = @()
    foreach ($job in @(Get-SyncQueueJobs -Path $Path)) {
        if ($job.Status -ne 'pending') { continue }
        try {
            $null = & $Handler $job
            $job.Status = 'completed'
            $job.Error = ''
        }
        catch {
            $job.Status = 'failed'
            $job.Error = $_.Exception.Message
        }
        $results += $job
        $all = @(Get-SyncQueueJobs -Path $Path)
        $idx = -1
        for ($i = 0; $i -lt $all.Count; $i++) { if ($all[$i].Id -eq $job.Id) { $idx = $i; break } }
        if ($idx -ge 0) { $all[$idx] = $job }
        $all | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $Path -Encoding utf8
    }
    return @($results)
}

Export-ModuleMember -Function @('New-SyncQueue', 'Get-SyncQueueJobs', 'Add-SyncQueueJob', 'Remove-SyncQueueJob', 'Invoke-SyncQueue')