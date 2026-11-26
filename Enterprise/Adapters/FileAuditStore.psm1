#Requires -Version 5.1
Set-StrictMode -Version 1.0

# FileAuditStore.psm1 — JSONL append-only audit store.
# Real, usable today. One JSON object per line, sha256 chain for integrity.

$script:AuditFile = $null

function Get-AuditFile {
    if ($script:AuditFile) { return $script:AuditFile }
    if ($env:GSYNC_AUDIT_FILE) { return $env:GSYNC_AUDIT_FILE }
    return (Join-Path ([System.IO.Path]::GetTempPath()) 'gsync-enterprise-audit.jsonl')
}

function Set-AuditFile {
    param([Parameter(Mandatory)][string]$Path)
    $script:AuditFile = $Path
}

function Add-AuditEntry {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Actor,
        [Parameter(Mandatory)][string]$Action,
        [string]$Resource = '*',
        [string]$Outcome = 'success',
        [hashtable]$Metadata = @{}
    )
    $path = Get-AuditFile
    $prev = ''
    if (Test-Path -LiteralPath $path -PathType Leaf) {
        $last = Get-Content -LiteralPath $path -Tail 1 -ErrorAction SilentlyContinue
        if ($last) { try { $prev = ($last | ConvertFrom-Json).hash } catch { } }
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
    # Store the exact JSON that was hashed so verification does not depend on
    # ConvertTo-Json property ordering (which differs between PS 5.1 and 7).
    $hashJson = $entry | ConvertTo-Json -Compress -Depth 5
    $hash = [System.BitConverter]::ToString(
        [System.Security.Cryptography.SHA256]::Create().ComputeHash(
            [System.Text.Encoding]::UTF8.GetBytes("$prev|$hashJson"))).Replace('-', '').ToLower()
    $entry['hash'] = $hash
    Add-Content -LiteralPath $path -Value ($entry | ConvertTo-Json -Compress -Depth 5) -Encoding utf8
    return $entry['hash']
}

function Read-AuditEntries {
    [CmdletBinding()]
    param([int]$Limit = 1000)
    $path = Get-AuditFile
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { return @() }
    return @((Get-Content -LiteralPath $path | ForEach-Object { try { $_ | ConvertFrom-Json } catch { $null } } | Where-Object { $_ }) | Select-Object -Last $Limit)
}

function Format-SyncAuditTimestamp {
    param($Value)
    if ($Value -is [datetime]) { return ([datetime]$Value).ToUniversalTime().ToString('o') }
    if ($Value -is [datetimeoffset]) { return ([datetimeoffset]$Value).ToUniversalTime().ToString('o') }
    return [string]$Value
}

function Test-AuditChain {
    [CmdletBinding()]
    param()
    $path = Get-AuditFile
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

Export-ModuleMember -Function @('Get-AuditFile', 'Set-AuditFile', 'Add-AuditEntry', 'Read-AuditEntries', 'Test-AuditChain')