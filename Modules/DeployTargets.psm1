<#
.SYNOPSIS
Runs deploy targets after a successful gsync sync. Best-effort: errors do not fail the sync.
#>

# Deploy-target registry. Built-in types stay in the switch below for
# compatibility; external types are discovered from Modules/DeployTargets.<Type>.psm1
# and must export Invoke-DeployTarget. This is the seam the playbook promised:
# adding a target no longer requires editing this file's switch.
$script:DeployTargetBuiltIns = @('script', 'http', 'ssh', 'smtp', 'slack', 'teams', 'discord', 'notify')
$script:DeployTargetRegistry = @{}

function Register-DeployTargetType {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory)][string]$ModulePath
    )
    $script:DeployTargetRegistry[[string]$Name.ToLowerInvariant()] = $ModulePath
}

function Get-DeployTargetTypes {
    [CmdletBinding()]
    [OutputType([string[]])]
    param()
    $types = @($script:DeployTargetBuiltIns)
    foreach ($key in @($script:DeployTargetRegistry.Keys)) { $types += [string]$key }
    return @($types | Select-Object -Unique)
}

function Import-DeployTargetTypes {
    [CmdletBinding()]
    param(
        [string]$Root = (Join-Path (Split-Path -Parent $PSScriptRoot) 'Modules'),
        [string[]]$AdditionalRoot = @()
    )
    $roots = @($Root) + @($AdditionalRoot | Where-Object { $_ })
    foreach ($r in $roots) {
        if (-not (Test-Path -LiteralPath $r -PathType Container)) { continue }
        foreach ($f in @(Get-ChildItem -LiteralPath $r -Filter 'DeployTargets.*.psm1' -File -ErrorAction SilentlyContinue)) {
            $type = [System.IO.Path]::GetFileNameWithoutExtension($f.Name) -replace '^DeployTargets\.', ''
            if ($type) { Register-DeployTargetType -Name $type -ModulePath $f.FullName }
        }
    }
}

function Invoke-SyncDeployTargets {
<#
.SYNOPSIS
Invoke all enabled deploy targets after sync.

.DESCRIPTION
Reads the deploy configuration from $cfg.deploy and executes each target.
Supported target types: script, http, ssh, email. Errors are logged but do not
fail sync; -PassThru returns one result object per target so callers and tests
can assert on the real exit code instead of parsing log lines.
#>
[CmdletBinding()]
param(
    # [object], not [hashtable]: the real caller passes the object produced by
    # ConvertFrom-Json (a PSCustomObject), which PowerShell 5.1 will not convert
    # to Hashtable. The binding error meant deploy targets never ran in
    # production while every hashtable-based test stayed green.
    [Parameter(Mandatory)][object]$Config,

    # Return per-target results instead of $true. Off by default so the sync
    # pipeline keeps its boolean contract.
    [switch]$PassThru
)

$results = New-Object System.Collections.Generic.List[object]

if (-not $Config) { return $true }
$deploy = $Config.deploy
if (-not $deploy -or -not $deploy.enabled) {
    if (Get-Command Write-Log -ErrorAction SilentlyContinue) {
        Write-Log (Get-LocaleMessage -Key 'gsync.msg.deploy.skipped') -Level Debug
    }
    if ($PassThru) { return @() }
    return $true
}
$targets = $deploy.targets
if (-not $targets -or $targets.Count -eq 0) {
    if ($PassThru) { return @() }
    return $true
}

$deployRoots = @()
    $hasTargetPaths = $false
    if ($deploy -is [System.Collections.IDictionary]) { $hasTargetPaths = $deploy.Contains('targetPaths') }
    elseif ($deploy) { $hasTargetPaths = ($deploy.PSObject.Properties.Name -contains 'targetPaths') }
    if ($hasTargetPaths -and $deploy.targetPaths) { $deployRoots = @($deploy.targetPaths) }
    Import-DeployTargetTypes -AdditionalRoot $deployRoots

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

    $exitCode = 0
    $output = ''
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
                }
                else {
                    Write-Log (Get-LocaleMessage -Key 'gsync.msg.deploy.httpUnavailable' -MessageArgs @($targetName)) -Level Warn
                    $exitCode = 0
                    $output = ''
                }
            }
            "ssh" {
                # Real remote execution via the OpenSSH client that ships with
                # Windows 10+/11, macOS and every GitHub runner. BatchMode=yes
                # means no interactive password prompt can hang the sync.
                $sshHost = $target.host
                if (-not $sshHost) { $sshHost = $target.target }
                $sshPort = $target.port -as [int]
                if (-not $sshPort) { $sshPort = 22 }
                $sshKey = $target.keyPath
                if (-not $sshKey -and $env:GSYNC_SSH_KEY) { $sshKey = $env:GSYNC_SSH_KEY }
                $sshCommand = $command

                if (-not $sshHost -or -not $sshCommand) {
                    Write-Log (Get-LocaleMessage -Key 'gsync.msg.deploy.sshIncomplete' -MessageArgs @($targetName)) -Level Warn
                    $exitCode = 0
                    $output = 'SSH target incomplete (host or command missing)'
                }
                elseif (-not (Get-Command ssh -ErrorAction SilentlyContinue)) {
                    Write-Log (Get-LocaleMessage -Key 'gsync.msg.deploy.sshUnavailable' -MessageArgs @($targetName)) -Level Warn
                    $exitCode = 127
                    $output = 'ssh client not found'
                }
                else {
                    $sshArgs = @(
                        '-o', 'BatchMode=yes',
                        '-o', "ConnectTimeout=$timeoutSec",
                        '-o', 'ServerAliveInterval=15',
                        '-o', "ServerAliveTimeout=$timeoutSec"
                    )
                    if ($sshPort -ne 22) { $sshArgs += @('-p', "$sshPort") }
                    if ($sshKey) { $sshArgs += @('-i', $sshKey) }
                    $sshArgs += @($sshHost, $sshCommand)
                    $sshOut = & ssh @sshArgs 2>&1
                    $exitCode = $LASTEXITCODE
                    $output = ($sshOut | ForEach-Object { "$_" }) -join "`n"
                }
            }
            "smtp" {
                # SMTP deploy target: gửi email thông báo kết quả sync qua SMTP server.
                # Cấu hình qua gsync.config.json deploy.targets[].smtpHost / smtpPort /
                # from / to / enableSsl; command dùng làm subject, message dùng làm body.
                $smtpHost = $target.smtpHost
                $smtpPort = $target.smtpPort -as [int]
                if (-not $smtpPort) { $smtpPort = 25 }
                $from = $target.from
                $to = $target.to
                $subject = $command
                if (-not $subject) { $subject = "gsync deploy: $targetName" }
                $body = $target.message
                if (-not $body) { $body = "gsync deploy target '$targetName' completed." }
                if (-not $smtpHost -or -not $to) {
                    Write-Log (Get-LocaleMessage -Key 'gsync.msg.deploy.smtpIncomplete' -MessageArgs @($targetName)) -Level Warn
                    $exitCode = 0
                    $output = 'SMTP target incomplete (host or recipient missing)'
                }
                else {
                    try {
                        $client = New-Object System.Net.Mail.SmtpClient($smtpHost, $smtpPort)
                        $client.EnableSsl = [bool]($target.enableSsl -eq $true)
                        if ($target.smtpUser -and $target.smtpPass) {
                            $client.Credentials = New-Object System.Net.NetworkCredential($target.smtpUser, $target.smtpPass)
                        }
                        $msg = New-Object System.Net.Mail.MailMessage($from, $to, $subject, $body)
                        $client.Send($msg)
                        $client.Dispose()
                        $exitCode = 0
                        $output = "SMTP mail sent to $to"
                    }
                    catch {
                        $exitCode = -1
                        $output = $_.Exception.Message
                        Write-Log (Get-LocaleMessage -Key 'gsync.msg.deploy.smtpFailed' -MessageArgs @($targetName, $_.Exception.Message)) -Level Error
                    }
                }
            }
            "slack" {
                # Slack deploy target: gửi thông báo qua Slack incoming webhook.
                # command là webhook URL, message là nội dung thông báo.
                $uri = $command
                $message = $target.message
                if (-not $message) { $message = "gsync deploy: $targetName completed" }
                if (-not $uri) {
                    Write-Log (Get-LocaleMessage -Key 'gsync.msg.deploy.slackIncomplete' -MessageArgs @($targetName)) -Level Warn
                    $exitCode = 0
                    $output = 'Slack target incomplete (webhook URL missing)'
                }
                else {
                    try {
                        $payload = @{ text = $message } | ConvertTo-Json -Depth 3
                        $response = Invoke-RestMethod -Uri $uri -Method Post -Body $payload -ContentType 'application/json' -TimeoutSec $timeoutSec
                        $exitCode = 0
                        $output = 'Slack message sent'
                    }
                    catch {
                        $exitCode = -1
                        $output = $_.Exception.Message
                        Write-Log (Get-LocaleMessage -Key 'gsync.msg.deploy.slackFailed' -MessageArgs @($targetName, $_.Exception.Message)) -Level Error
                    }
                }
            }
            "teams" {
                # Microsoft Teams deploy target: gửi thông báo qua Teams incoming webhook.
                # command là webhook URL, message là nội dung thông báo (MessageCard format).
                $uri = $command
                $message = $target.message
                if (-not $message) { $message = "gsync deploy: $targetName completed" }
                if (-not $uri) {
                    Write-Log (Get-LocaleMessage -Key 'gsync.msg.deploy.teamsIncomplete' -MessageArgs @($targetName)) -Level Warn
                    $exitCode = 0
                    $output = 'Teams target incomplete (webhook URL missing)'
                }
                else {
                    try {
                        $payload = @{ title = "gsync deploy: $targetName"; text = $message } | ConvertTo-Json -Depth 3
                        $response = Invoke-RestMethod -Uri $uri -Method Post -Body $payload -ContentType 'application/json' -TimeoutSec $timeoutSec
                        $exitCode = 0
                        $output = 'Teams message sent'
                    }
                    catch {
                        $exitCode = -1
                        $output = $_.Exception.Message
                        Write-Log (Get-LocaleMessage -Key 'gsync.msg.deploy.teamsFailed' -MessageArgs @($targetName, $_.Exception.Message)) -Level Error
                    }
                }
            }
            "discord" {
                # Discord deploy target: gửi thông báo qua Discord webhook.
                # command là webhook URL, message là nội dung thông báo.
                $uri = $command
                $message = $target.message
                if (-not $message) { $message = "gsync deploy: $targetName completed" }
                if (-not $uri) {
                    Write-Log (Get-LocaleMessage -Key 'gsync.msg.deploy.discordIncomplete' -MessageArgs @($targetName)) -Level Warn
                    $exitCode = 0
                    $output = 'Discord target incomplete (webhook URL missing)'
                }
                else {
                    try {
                        $payload = @{ content = $message } | ConvertTo-Json -Depth 3
                        $response = Invoke-RestMethod -Uri $uri -Method Post -Body $payload -ContentType 'application/json' -TimeoutSec $timeoutSec
                        $exitCode = 0
                        $output = 'Discord message sent'
                    }
                    catch {
                        $exitCode = -1
                        $output = $_.Exception.Message
                        Write-Log (Get-LocaleMessage -Key 'gsync.msg.deploy.discordFailed' -MessageArgs @($targetName, $_.Exception.Message)) -Level Error
                    }
                }
            }
            default {
                $modulePath = $null
                if ($script:DeployTargetRegistry.ContainsKey($targetType)) { $modulePath = [string]$script:DeployTargetRegistry[$targetType] }
                if ($modulePath -and (Test-Path -LiteralPath $modulePath -PathType Leaf)) {
                    try {
                        $targetModule = Import-Module $modulePath -Force -DisableNameChecking -PassThru -ErrorAction Stop
                        if ($targetModule -and ($targetModule.ExportedFunctions.Keys -contains 'Invoke-DeployTarget')) {
                            $targetResult = & $targetModule { param($Target, $Config) Invoke-DeployTarget -Target $Target -Config $Config } $target $Config
                            if ($targetResult -is [System.Collections.IDictionary]) {
                                if ($targetResult.Contains('ExitCode')) { $exitCode = [int]$targetResult['ExitCode'] }
                                else { $exitCode = 0 }
                                if ($targetResult.Contains('Output')) { $output = [string]$targetResult['Output'] }
                            }
                            elseif ($null -ne $targetResult) {
                                $exitCode = 0
                                $output = [string]$targetResult
                            }
                            else {
                                $exitCode = 0
                                $output = 'registered target returned no result'
                            }
                        }
                        else {
                            Write-Log (Get-LocaleMessage -Key 'gsync.msg.deploy.unknownType' -MessageArgs @($targetName, "$targetType (module has no Invoke-DeployTarget)")) -Level Warn
                            $exitCode = 0
                            $output = 'registered target module missing Invoke-DeployTarget'
                        }
                    }
                    catch {
                        $exitCode = -1
                        $output = $_.Exception.Message
                        Write-Log (Get-LocaleMessage -Key 'gsync.msg.deploy.threw' -MessageArgs @($targetName, $_.Exception.Message)) -Level Error
                    }
                }
                else {
                    Write-Log (Get-LocaleMessage -Key 'gsync.msg.deploy.unknownType' -MessageArgs @($targetName, $targetType)) -Level Warn
                    $exitCode = 0
                    $output = 'Unknown target type'
                }
            }
            "notify" {
                # Notify deploy target: sends a status notification via Alerting module
                # Uses the same payload shape as Send-SyncNotification so it is
                # consistent with webhook/slack/teams/email channels.
                $notifyMessage = $target.message
                if (-not $notifyMessage) { $notifyMessage = "gsync deploy: $targetName completed" }
                $notifyStatus = $target.status
                if (-not $notifyStatus) { $notifyStatus = 'success' }
                Write-Log (Get-LocaleMessage -Key 'gsync.msg.deploy.notifyRunning' -MessageArgs @($targetName)) -Level Info
                if (Get-Command Send-SyncNotification -ErrorAction SilentlyContinue) {
                    Send-SyncNotification -Config $Config -Status $notifyStatus -Message $notifyMessage -Data @{ target = $targetName; type = 'notify' }
                    $exitCode = 0
                    $output = "Notification sent: $notifyMessage"
                } else {
                    Write-Log (Get-LocaleMessage -Key 'gsync.msg.deploy.notifyUnavailable' -MessageArgs @($targetName)) -Level Warn
                    $exitCode = 0
                    $output = 'Send-SyncNotification not available'
                }
            }
        }
        Write-SubLog (Get-LocaleMessage -Key 'gsync.msg.deploy.targetCompleted' -MessageArgs @($targetName, $exitCode)) -Level Debug
    }
    catch {
        $exitCode = -1
        $output = $_.Exception.Message
        Write-Log (Get-LocaleMessage -Key 'gsync.msg.deploy.threw' -MessageArgs @($targetName, $_.Exception.Message)) -Level Error
    }

    $results.Add([pscustomobject]@{
            Name     = $targetName
            Type     = $targetType
            ExitCode = $exitCode
            Output   = $output
        })

    if ($exitCode -ne 0 -and $exitCode -ne '') {
        Write-SubLog (Get-LocaleMessage -Key 'gsync.msg.deploy.failed' -MessageArgs @($targetName, $exitCode)) -Level Warn
        if ($onFailure -eq 'abort') { Write-SubLog (Get-LocaleMessage -Key 'gsync.msg.deploy.abort' -MessageArgs @($targetName)) -Level Warn }
    }
    else {
        Write-SubLog (Get-LocaleMessage -Key 'gsync.msg.deploy.succeeded' -MessageArgs @($targetName)) -Level Info
    }
}
Write-Log (Get-LocaleMessage -Key 'gsync.msg.deploy.finished') -Level Info

if ($PassThru) {
    $arr = @($results.ToArray())
    if ($arr.Count -eq 0) { return @() }
    return ,$arr
}
return $true
}

Export-ModuleMember -Function @('Invoke-SyncDeployTargets', 'Register-DeployTargetType', 'Get-DeployTargetTypes', 'Import-DeployTargetTypes')