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

    # Determine severity level for filtering
    $norm = switch ($Status.ToLowerInvariant()) {
        'success'  { 'success' }
        'failure'  { 'error' }
        'blocked'  { 'error' }
        'rollback' { 'rollback' }
        default    { $Status }
    }

    # Severity threshold from config. Rank: Info < Warn < Error < Critical.
    # 'success'/'rollback' are STATUSES, not severities: they have no rank and
    # are governed by their own on* gate, never by this threshold. The earlier
    # comparison was inverted, so the default 'Info' threshold dropped exactly
    # the error/warn notifications it was supposed to send.
    $cfg = $Config.alerting
    $minSeverity = if ($cfg -and $cfg.minSeverity) { $cfg.minSeverity } else { 'Info' }
    $severityOrder = @{ 'Info' = 1; 'Warn' = 2; 'Error' = 3; 'Critical' = 4 }
    $statusRank    = $severityOrder[$norm]
    $thresholdRank = $severityOrder[$minSeverity]
    if ($null -ne $statusRank -and $null -ne $thresholdRank -and $statusRank -lt $thresholdRank) {
        return
    }

    $payload = @{
        status    = $norm
        message   = $Message
        repo      = (Get-Location).Path
        timestamp = (Get-Date).ToString('o')
    }
    if ($Data) { foreach ($k in $Data.Keys) { $payload[$k] = $Data[$k] } }

    # 1. Send to configured channels (new style)
    if ($cfg -and $cfg.channels) {
        foreach ($channel in $cfg.channels) {
            if (-not $channel.enabled) { continue }
            $type = ([string]$channel.type).ToLower()
            $chConfig = $channel.config

            switch ($type) {
                "webhook" {
                    # NOTE: `-or` returns a BOOLEAN in PowerShell, so
                    # `$a -or $b` assigned the literal $true as the URL and the
                    # POST went to "True". Resolve the fallback explicitly.
                    $url = $chConfig.url
                    if (-not $url) { $url = $cfg.webhookUrl }
                    if ($url) {
                        $headers = @{ 'Content-Type' = 'application/json' }
                        if ($chConfig.token) { $headers['Authorization'] = "Bearer $($chConfig.token)" }
                        $body = ($payload | ConvertTo-Json -Compress -Depth 3)
                        Invoke-SyncHttpPost -Uri $url -Body $body -Headers $headers -OkLog "Alert sent to webhook channel '$($channel.name)' ($norm)"
                    }
                }
                "slack" {
                    # Slack incoming webhook
                    $url = $chConfig.webhookUrl
                    if (-not $url) { $url = $cfg.webhookUrl }
                    if ($url) {
                        $slackBody = @{
                            text = "$($norm): $Message"
                            attachments = @(@{
                                color = switch ($norm) {
                                    'success' { 'good' }
                                    'error' { 'danger' }
                                    'rollback' { 'warning' }
                                    default { 'info' }
                                }
                                text = $Message
                            })
                        } | ConvertTo-Json -Compress -Depth 3
                        Invoke-SyncHttpPost -Uri $url -Body $slackBody -Headers @{'Content-Type' = 'application/json'} -OkLog "Alert sent to Slack channel '$($channel.name)' ($norm)"
                    }
                }
                "teams" {
                    # Teams webhook
                    $url = $chConfig.webhookUrl
                    if (-not $url) { $url = $cfg.webhookUrl }
                    if ($url) {
                        $teamsBody = @{
                            "@type" = "MessageCard"
                            "@context" = "http://schema.org/extensions"
                            summary = "$($norm): $Message"
                            themeColor = switch ($norm) {
                                'success' { '0076D7' }
                                'error' { 'FF0000' }
                                'rollback' { 'FFA500' }
                                default { '0076D7' }
                            }
                            sections = @(@{
                                activityTitle = "$($norm): $Message"
                                activitySubtitle = $payload.repo
                                facts = @(@{
                                    title = "Status"
                                    value = $norm
                                })
                            })
                        } | ConvertTo-Json -Compress -Depth 3
                        Invoke-SyncHttpPost -Uri $url -Body $teamsBody -Headers @{'Content-Type' = 'application/json'} -OkLog "Alert sent to Teams channel '$($channel.name)' ($norm)"
                    }
                }
                "email" {
                    # Real SMTP delivery. The password NEVER lives in
                    # gsync.config.json - it comes from GSYNC_SMTP_PASSWORD, so
                    # the config stays safe to commit.
                    $recipient = $chConfig.recipient
                    if (-not $recipient) { $recipient = $cfg.emailRecipient }
                    $smtpHost = $chConfig.smtpHost
                    if (-not $smtpHost) { $smtpHost = $cfg.smtpHost }
                    $smtpPort = $chConfig.smtpPort -as [int]
                    if (-not $smtpPort) { $smtpPort = 587 }
                    $smtpUser = $chConfig.username
                    if (-not $smtpUser) { $smtpUser = $cfg.smtpUser }
                    $smtpPass = $env:GSYNC_SMTP_PASSWORD
                    $mailFrom = $chConfig.from
                    if (-not $mailFrom) { $mailFrom = $cfg.emailFrom }

                    if (-not $smtpHost -or -not $recipient -or -not $mailFrom) {
                        Write-Log (Get-LocaleMessage -Key 'gsync.msg.alerting.emailSkipped' -MessageArgs @($recipient)) -Level Warn
                    }
                    else {
                        $sent = $false
                        try {
                            $smtpClient = New-Object System.Net.Mail.SmtpClient($smtpHost, $smtpPort)
                            if ($null -ne $chConfig.ssl) { $smtpClient.EnableSsl = [bool]$chConfig.ssl } else { $smtpClient.EnableSsl = $true }
                            if ($smtpUser -and $smtpPass) {
                                $smtpClient.Credentials = New-Object System.Net.NetworkCredential($smtpUser, $smtpPass)
                            }
                            $subject = "gsync alert: $norm"
                            if ($payload.repo) { $subject = "$subject - $($payload.repo)" }
                            $mail = New-Object System.Net.Mail.MailMessage($mailFrom, $recipient, $subject, $Message)
                            $smtpClient.Send($mail)
                            $sent = $true
                        }
                        catch {
                            Write-Log (Get-LocaleMessage -Key 'gsync.msg.alerting.emailFailed' -MessageArgs @($recipient, $_.Exception.Message)) -Level Warn
                        }
                        if ($sent) {
                            Write-Log (Get-LocaleMessage -Key 'gsync.msg.alerting.email' -MessageArgs @($recipient, $norm, $Message)) -Level Info
                        }
                    }
                }
                "discord" {
                    # Discord incoming webhook. Uses the same best-effort HTTP
                    # transport as webhook/slack/teams.
                    $url = $chConfig.webhookUrl
                    if (-not $url) { $url = $cfg.webhookUrl }
                    if ($url) {
                        $discordBody = @{
                            content = "**$($norm)**: $Message"
                            embeds = @(@{
                                title = "gsync alert"
                                description = $Message
                                color = switch ($norm) {
                                    'success' { 5763719 }   # green
                                    'error'   { 15548997 }  # red
                                    'rollback' { 16776960 } # yellow
                                    default { 0 }           # default
                                }
                                timestamp = $payload.timestamp
                                footer = @{ text = $payload.repo }
                            })
                        } | ConvertTo-Json -Compress -Depth 3
                        Invoke-SyncHttpPost -Uri $url -Body $discordBody -Headers @{'Content-Type' = 'application/json'} -OkLog (Get-LocaleMessage -Key 'gsync.msg.alerting.discordSent' -MessageArgs @($channel.name, $norm))
                    }
                }
            }
        }
    }

    # 2. Legacy single-webhook fallbacks are handled below, once, with their
    #    on* gates. Keeping a second copy here sent every notification twice
    #    and ignored onError/onSuccess/onRollback.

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
