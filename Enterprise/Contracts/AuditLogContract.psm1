#Requires -Version 5.1
Set-StrictMode -Version 1.0

# AuditLogContract.psm1 — append-only audit trail skeleton.
#
# CONTRACT:
#   Write-AuditEntry   -> void  (actor, action, resource, outcome, metadata)
#   Get-AuditTrail     -> object[] (filtered)
#   Test-AuditIntegrity -> bool  (hash chain intact)
#
# Skeleton stores entries in a JSONL file under $env:GSYNC_AUDIT_PATH (or a
# temp file) and computes a sha256 chain so the integrity check is real even
# before a real store (database/WORM) is wired.

$script:AuditPath = $null
$script:AuditChain = @()

function Get-AuditPath {
    if ($script:AuditPath) { return $script:AuditPath }
    if ($env:GSYNC_AUDIT_PATH) { return $env:GSYNC_AUDIT_PATH }
    return (Join-Path ([System.IO.Path]::GetTempPath()) 'gsync-audit.jsonl')
}

function Set-AuditPath {
    param([Parameter(Mandatory)][string]$Path)
    $script:AuditPath = $Path
    $script:AuditChain = @()
}

function Write-AuditEntry {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Actor,
        [Parameter(Mandatory)][string]$Action,
        [string]$Resource = '*',
        [ValidateSet('success', 'failure', 'denied')][string]$Outcome = 'success',
        [hashtable]$Metadata = @{},
        [switch]$Strict
    )
    if ($Strict) { throw [System.NotImplementedException]::new('Write-AuditEntry: wire immutable store') }
    $path = Get-AuditPath
    $prev = ''
    if (Test-Path -LiteralPath $path -PathType Leaf) {
        $last = Get-Content -LiteralPath $path -Tail 1 -ErrorAction SilentlyContinue
        if ($last) { try { $prev = ($last | ConvertFrom-Json).hash } catch { $prev = '' } }
    }
    $entry = [ordered]@{
        ts       = (Get-Date).ToUniversalTime().ToString('o')
        actor    = $Actor
        action   = $Action
        resource = $Resource
        outcome  = $Outcome
        metadata = $Metadata
        prev     = $prev
    }
    $hashJson = $entry | ConvertTo-Json -Compress -Depth 5
    $hash = [System.BitConverter]::ToString(
        [System.Security.Cryptography.SHA256]::Create().ComputeHash(
            [System.Text.Encoding]::UTF8.GetBytes("$prev|$hashJson"))).Replace('-', '').ToLower()
    $entry['hash'] = $hash
    $final = $entry | ConvertTo-Json -Compress -Depth 5
    Add-Content -LiteralPath $path -Value $final -Encoding utf8
}

function Get-AuditTrail {
    [CmdletBinding()]
    param(
        [datetime]$Since,
        [string]$Actor,
        [string]$Action,
        [int]$Limit = 1000
    )
    $path = Get-AuditPath
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { return @() }
    $entries = @(Get-Content -LiteralPath $path | ForEach-Object { try { $_ | ConvertFrom-Json } catch { $null } } | Where-Object { $_ })
    if ($Since) { $entries = @($entries | Where-Object { [datetime]$_.ts -ge $Since }) }
    if ($Actor) { $entries = @($entries | Where-Object { $_.actor -eq $Actor }) }
    if ($Action) { $entries = @($entries | Where-Object { $_.action -eq $Action }) }
    return @($entries | Select-Object -Last $Limit)
}

function Format-SyncAuditTimestamp {
    param($Value)
    # PS 7 ConvertFrom-Json turns an ISO 'Z' string into DateTime; PS 5.1
    # leaves it as a string. Normalize BOTH back to the exact written form so
    # the hash chain is portable across runtimes.
    if ($Value -is [datetime]) { return ([datetime]$Value).ToUniversalTime().ToString('o') }
    if ($Value -is [datetimeoffset]) { return ([datetimeoffset]$Value).ToUniversalTime().ToString('o') }
    return [string]$Value
}

function Test-AuditIntegrity {
    [CmdletBinding()]
    param([switch]$Strict)
    if ($Strict) { throw [System.NotImplementedException]::new('Test-AuditIntegrity: wire WORM store') }
    $path = Get-AuditPath
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { return $true }
    $prev = ''
    foreach ($line in Get-Content -LiteralPath $path) {
        if (-not $line) { continue }
        try { $e = $line | ConvertFrom-Json } catch { return $false }
        $rebuild = [ordered]@{
            ts       = Format-SyncAuditTimestamp -Value $e.ts
            actor    = $e.actor
            action   = $e.action
            resource = $e.resource
            outcome  = $e.outcome
            metadata = $e.metadata
            prev     = $e.prev
        }
        $hashJson = $rebuild | ConvertTo-Json -Compress -Depth 5
        $calc = [System.BitConverter]::ToString(
            [System.Security.Cryptography.SHA256]::Create().ComputeHash(
                [System.Text.Encoding]::UTF8.GetBytes("$($e.prev)|$hashJson"))).Replace('-', '').ToLower()
        if ($calc -ne $e.hash) { return $false }
        if ($e.prev -ne $prev) { return $false }
        $prev = $e.hash
    }
    return $true
}

Export-ModuleMember -Function @('Get-AuditPath', 'Set-AuditPath', 'Write-AuditEntry', 'Get-AuditTrail', 'Test-AuditIntegrity')