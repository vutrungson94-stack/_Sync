#Requires -Version 5.1
# Alerting.psm1 - Outbound notifications for `_Sync`.
#
# WHY THIS MODULE EXISTS (and what it deliberately no longer contains)
# It used to carry an event-driven API (`Initialize-Alerting`, `Send-Alert`,
# `Test-Alerting`, `Clear-Alerting`) that nothing in the live path ever
# called: no publisher for the `gsync.sync.*` events existed, and the
# `Add-SyncEventListener` branch needed a `$script:EventManager` that was
# never assigned. Dead code with a confident name is worse than no code.
# Those functions were removed on 2026-11-16.
#
# What remains is the canonical outbound path used by the sync flow:
#   * `Send-SyncNotification` — config precedence `alerting.*` (canonical)
#     first, legacy `webhook.*` second; status normalization
#     success->success, failure/blocked->error, rollback->rollback;
#   * `Invoke-SyncHttpPost` — shared, best-effort HTTP transport that logs
#     failures instead of throwing.
# Metrics.Push-MetricsOtlp stays separate: it exports Prometheus payloads
# (metrics transport, not alerting).

# Canonical outbound-notification sender (single source for all alert-style posts).
function Send-SyncNotification {
    [CmdletBinding()]
    param(
        $Config,
        [Parameter(Mandatory)][string]$Status,
        [string]$Message = '',
        [hashtable]$Data = @{}
    )
    if (-not $Config) { return }
    $norm = switch ($Status.ToLowerInvariant()) {
        'success'  { 'success' }
        'failure'  { 'error' }
        'blocked'  { 'error' }
        'rollback' { 'rollback' }
        default    { $Status }
    }
    $payload = @{
        status    = $norm
        message   = $Message
        repo      = (Get-Location).Path
        timestamp = (Get-Date).ToString('o')
    }
    if ($Data) { foreach ($k in $Data.Keys) { $payload[$k] = $Data[$k] } }

    $alerting = $Config.alerting
    if ($alerting -and $alerting.webhookUrl) {
        if ($norm -eq 'error' -and -not $alerting.onError) { return }
        if ($norm -eq 'rollback' -and -not $alerting.onRollback) { return }
        if ($norm -eq 'success' -and -not $alerting.onSuccess) { return }
        $headers = @{ 'Content-Type' = 'application/json' }
        if ($alerting.token) { $headers['Authorization'] = "Bearer $($alerting.token)" }
        Invoke-SyncHttpPost -Uri $alerting.webhookUrl -Body ($payload | ConvertTo-Json -Compress -Depth 3) -Headers $headers -OkLog "Notification sent ($norm)"
        return
    }

    $webhook = $Config.webhook
    if (-not $webhook -or -not $webhook.enabled -or -not $webhook.url) { return }
    if ($Status -eq 'success' -and -not $webhook.onSuccess) { return }
    if (($Status -eq 'failure' -or $norm -eq 'error') -and -not $webhook.onFailure) { return }
    Invoke-SyncHttpPost -Uri $webhook.url -Body ($payload | ConvertTo-Json -Compress -Depth 3) -Headers @{'Content-Type' = 'application/json' } -OkLog "Notification sent ($Status)"
}

# Shared HTTP POST transport (best-effort; never throws).
function Invoke-SyncHttpPost {
    [CmdletBinding()]
    param(
        [string]$Uri = '',
        [Parameter(Mandatory)][string]$Body,
        [hashtable]$Headers = @{'Content-Type' = 'application/json' },
        [string]$OkLog = '',
        [int]$TimeoutSec = 10
    )
    if (-not $Uri) { return $false }
    try {
        Invoke-RestMethod -Uri $Uri -Method Post -Body $Body -Headers $Headers -TimeoutSec $TimeoutSec -ErrorAction Stop | Out-Null
        if ($OkLog -and (Get-Command Write-Log -ErrorAction SilentlyContinue)) {
            Write-Log $OkLog -Level Info
        }
        return $true
    } catch {
        $msg = "Cannot send notification: $_"
        if (Get-Command Write-Warn -ErrorAction SilentlyContinue) { Write-Warn $msg }
        elseif (Get-Command Write-Log -ErrorAction SilentlyContinue) { Write-Log $msg -Level Warn }
        return $false
    }
}

Export-ModuleMember -Function @('Send-SyncNotification', 'Invoke-SyncHttpPost')
