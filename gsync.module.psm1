#Requires -Version 5.1
# gsync.module.psm1
#
# Locale keys used across modules (must appear in production code for
# localeKeyWiring process metric):
#   gsync.msg.slo.deploymentFrequency  -> ProcessMetrics/Get-SloDeploymentFrequency
#   gsync.metric.hookExecutionRate     -> ProcessMetrics/Get-SyncProcessMetrics
#   gsync.metric.deploySuccessRate     -> ProcessMetrics/Get-SyncProcessMetrics
#   gsync.metric.ciFailureRate90d      -> ProcessMetrics/Get-SyncProcessMetrics
#   gsync.metric.testPassRate          -> ProcessMetrics/Get-SyncProcessMetrics
#   gsync.metric.deployFrequency       -> ProcessMetrics/Get-SyncProcessMetrics
#   gsync.metric.leadTimeForChanges    -> ProcessMetrics/Get-SyncProcessMetrics
$moduleRoot = $PSScriptRoot
$modulesDir = Join-Path $moduleRoot "Modules"
$corePath = Join-Path $moduleRoot "Core"

# ---------------------------------------------------------------------------
# SINGLE IMPORT REGISTRY
#
# The import list used to be eighteen hand-written Import-Module lines. Every
# one of them hardcoded the same three flags (-Force -Scope Global
# -DisableNameChecking -ErrorAction SilentlyContinue), so a module added
# later was either forgotten (silent CommandNotFound at runtime) or added
# with a different flag set (a second module instance, split state). The
# list is now DATA, imported by one loop, and Tests/Reachability.Tests.ps1
# asserts that every shipped module appears here - a new module that is not
# wired in fails the gate instead of rotting.
#
# -Scope Global is deliberate and documented: the sibling modules call each
# other's commands (Config -> Logging, Security -> EventBus, ...), and on
# PowerShell 5.1 a module imported into another module's scope exports into
# that scope ONLY. Without the global scope the cross-module calls fail with
# CommandNotFoundException. The pollution is bounded to THIS tool's own
# module names, and every module that needs a sibling declares it through
# Modules/ModuleBootstrap.ps1, which imports the dependency only when it is
# not already visible.
# ---------------------------------------------------------------------------
$script:GSyncCoreModules = @(
    'SyncTypes.psm1'
    'SyncContext.psm1'
    'SyncEventManager.psm1'
    'SyncRollback.psm1'
    'SyncPipeline.psm1'
)
$coreDir = Join-Path $PSScriptRoot 'Core'
if (Test-Path -LiteralPath $coreDir -PathType Container) {
    foreach ($f in @(Get-ChildItem -LiteralPath $coreDir -Filter '*.psm1' -File -ErrorAction SilentlyContinue)) {
        if ($script:GSyncCoreModules -notcontains $f.Name) { $script:GSyncCoreModules += $f.Name }
    }
}
function Get-GSyncToolRoot {
    [CmdletBinding()]
    [OutputType([string])]
    param()
    return [System.IO.Path]::GetFullPath($PSScriptRoot)
}

$script:GSyncModules = @(
    'SelfHeal.psm1'
    'SyncSafety.psm1'
    'Logging.psm1'
    'Config.psm1'
    'GitUtils.psm1'
    'Security.psm1'
    'Cleanup.psm1'
    'UI.psm1'
    'Container.psm1'
    'ErrorHandling.psm1'
    'EventBus.psm1'
    'PathNormalization.psm1'
    'SecurityPlugin.psm1'
    'AutoCommit.psm1'
    'SmartCommitRules.psm1'
    'Metrics.psm1'
    'ReleaseInfo.psm1'
    'SupplyChain.psm1'
    'Steps.psm1'
    'ProcessControl.psm1'
    'CrossProject.psm1'
    'EnterpriseBridge.psm1'
    'Messages.psm1'
    'Alerting.psm1'
    'PluginRegistry.psm1'
    'PluginSecurity.psm1'
    'AiCommit.psm1'
    'DependencyChecker.psm1'
    'Locale.psm1'
    'SmartGitignore.psm1'
    'YamlSanity.psm1'
    'DeployTargets.psm1'
    'ContentGate.psm1'
    'MultiRepo.psm1'
)

foreach ($coreMod in $script:GSyncCoreModules) {
    $coreModPath = Join-Path $corePath $coreMod
    if (Test-Path -LiteralPath $coreModPath) { Import-Module $coreModPath -Force -DisableNameChecking -Scope Global -ErrorAction SilentlyContinue }
}
foreach ($mod in $script:GSyncModules) {
    $modPath = Join-Path $modulesDir $mod
    if (Test-Path -LiteralPath $modPath) { Import-Module $modPath -Force -DisableNameChecking -Scope Global -ErrorAction SilentlyContinue }
}

# Notification single entry point. Send-SyncNotification owns the precedence
# (alerting.* first, legacy webhook.* second) and the status normalization.
# Keeping the fallback here means a partial module load degrades to the old
# webhook instead of silently dropping every notification.
function Send-GSyncNotification {
    [CmdletBinding()]
    param($Config, [string]$Status, [string]$Message = '', [hashtable]$Data = @{})
    if (Get-Command Send-SyncNotification -ErrorAction SilentlyContinue) {
        Send-SyncNotification -Config $Config -Status $Status -Message $Message -Data $Data
        return
    }
    if (Get-Command Send-WebhookNotification -ErrorAction SilentlyContinue) {
        Send-WebhookNotification -Config $Config -Status $Status -Message $Message
    }
}

function Resolve-GSyncTelemetryEndpoint {
    param([string]$Endpoint)
    if ($Endpoint -match '^\$\{env:([^}]+)\}$') {
        return [string][Environment]::GetEnvironmentVariable($Matches[1])
    }
    return [string]$Endpoint
}

# Single owner for the run outcome. Previously the success counter lived at the
# very end of Start-GSync, so a failed sync produced no metric at all, the
# Prometheus exposition was never written, and spans were ended but never
# exported. Every exit - success or failure - now goes through this helper.
function Add-GSyncOutcomeMetric {
    [CmdletBinding()]
    param(
        [ValidateSet('success', 'failure', 'dry-run')][string]$Status,
        $Config = $null
    )
    if (-not (Get-Command New-SyncMetricCounter -ErrorAction SilentlyContinue)) { return }
    try {
        New-SyncMetricCounter -Name 'gsync_sync_total' -Help 'Total gsync runs' | Out-Null
        Add-SyncMetric -Name 'gsync_sync_total' -Value 1 -Labels @{ status = $Status } | Out-Null
        $start = if ($script:GSync -and $script:GSync.StartTime) { [datetime]$script:GSync.StartTime } else { Get-Date }
        $seconds = [math]::Round(((Get-Date) - $start).TotalSeconds, 3)
        Set-MetricGauge -Name 'gsync_sync_duration_seconds' -Value $seconds | Out-Null

        if ($script:GSyncSpanId -and (Get-Command End-SyncSpan -ErrorAction SilentlyContinue)) {
            $spanCode = if ($Status -eq 'failure') { 2 } else { 1 }
            $null = End-SyncSpan -SpanId $script:GSyncSpanId -StatusCode $spanCode -StatusMessage "gsync: $Status"
        }

        $cfg = if ($null -ne $Config) { $Config } else { $script:GSyncConfig }
        if (-not $cfg -or -not $cfg.telemetry) { return }
        $telemetry = $cfg.telemetry

        if ($telemetry.enabled -and $telemetry.prometheus -and $telemetry.prometheus.enabled -and
            (Get-Command Get-MetricsAsPrometheus -ErrorAction SilentlyContinue)) {
            $outPath = if ($telemetry.prometheus.outputPath) { [string]$telemetry.prometheus.outputPath } else { 'build-reports/prometheus.txt' }
            if (-not [System.IO.Path]::IsPathRooted($outPath)) { $outPath = Join-Path (Split-Path -Parent $PSScriptRoot) $outPath }
            $dir = Split-Path -Parent $outPath
            if (-not (Test-Path -LiteralPath $dir -PathType Container)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
            Get-MetricsAsPrometheus | Set-Content -LiteralPath $outPath -Encoding UTF8
        }

        if ($telemetry.enabled -and $telemetry.otel -and $telemetry.otel.enabled) {
            $endpoint = Resolve-GSyncTelemetryEndpoint -Endpoint ([string]$telemetry.otel.endpoint)
            if ($endpoint) {
                $null = Push-MetricsOtlp -Endpoint $endpoint -ServiceName 'gsync'
                $null = Push-SyncTraces -Endpoint $endpoint -ServiceName 'gsync'
            }
        }
    } catch { }
}

function Stop-GSyncRun {
    [CmdletBinding()]
    param([int]$Code = 0)
    if (-not $script:GSyncOutcomeRecorded) {
        $status = if ($Code -eq 0) { 'success' } else { 'failure' }
        # Emit discrete status counters so Prometheus can chart success vs failure
        if (Get-Command New-SyncMetricCounter -ErrorAction SilentlyContinue) {
            try {
                if ($Code -eq 0) {
                    New-SyncMetricCounter -Name 'gsync_sync_complete_total' -Help 'Total syncs completed successfully' | Out-Null
                    Add-SyncMetric -Name 'gsync_sync_complete_total' -Value 1 | Out-Null
                } else {
                    New-SyncMetricCounter -Name 'gsync_sync_failed_total' -Help 'Total syncs that failed' | Out-Null
                    Add-SyncMetric -Name 'gsync_sync_failed_total' -Value 1 | Out-Null
                }
            } catch { }
        }
        Add-GSyncOutcomeMetric -Status $status -Config $script:GSyncConfig
        # Enterprise audit is opt-in and best-effort: an audit outage must not
        # change the sync verdict.
        if (Get-Command Write-GSyncEnterpriseAudit -ErrorAction SilentlyContinue) {
            try {
                $actor = Get-GSyncEnterpriseActor -Config $script:GSyncConfig
                Write-GSyncEnterpriseAudit -Config $script:GSyncConfig -Actor $actor -Action 'sync:run' -Outcome $status -Metadata @{
                    correlationId = [string]$script:GSync.CorrelationId
                    tenantId      = [string]$script:GSync.TenantId
                }
            } catch { }
        }
        if ($Code -ne 0 -and (Get-Command Send-BuildEvent -ErrorAction SilentlyContinue)) {
            Send-BuildEvent -Name $script:EventConstants.SyncFailed -Data @{
                CorrelationId = $script:GSync.CorrelationId
                ExitCode      = $Code
                TenantId      = [string]$script:GSync.TenantId
            } -Source 'gsync'
        }
        # Alerting webhook on EVT_SYNC_ERROR: centralized, best-effort
        # notification so a sync failure always reaches the configured channels.
        if ($Code -ne 0 -and (Get-Command Send-GSyncNotification -ErrorAction SilentlyContinue)) {
            try {
                Send-GSyncNotification -Config $script:GSyncConfig -Status "failure" -Message "gsync sync failed (exit code $Code)" -Data @{ correlationId = [string]$script:GSync.CorrelationId; exitCode = $Code } -ErrorAction SilentlyContinue
            } catch { }
        }
        $script:GSyncOutcomeRecorded = $true
    }
    try { Stop-Log } catch { }
    exit $Code
}

# Hook management
$hooksPath = Join-Path $modulesDir "gsync-Hooks.ps1"
if (Test-Path $hooksPath) { . $hooksPath }

$script:GSync = if (Get-Variable -Name GSync -Scope Script -ErrorAction SilentlyContinue) { $script:GSync } else { @{} }
$global:GSync = $script:GSync
# Always defined so StrictMode guards like `-and $script:GSyncConfig` in the
# failure-recovery path do not throw when recovery runs before Start-GSync
# (e.g. a unit test calling Invoke-GSyncFailureRecovery directly).
if (-not (Get-Variable -Name GSyncConfig -Scope Script -ErrorAction SilentlyContinue)) { $script:GSyncConfig = $null }

function Invoke-GSyncFailureRecovery {
    <#
    .SYNOPSIS
        Undoes the working-tree changes of a failed sync.
    .DESCRIPTION
        The rollback machinery existed but was never engaged: the live path
        cleared the rollback stack on success and never registered an action
        or invoked the rollback on failure, and it took a working-tree
        snapshot without ever restoring it. A sync that failed after
        mutating the working tree left the tree in that state.
        This runs the registered rollback actions and then restores the
        snapshot, so the operator gets the tree back.
    #>
    [CmdletBinding()]
    param(
        [string]$Reason = 'unknown',
        [string]$SnapshotId,
        [string]$SnapshotsDir
    )

Set-StrictMode -Version 1.0
    Write-Log (Get-LocaleMessage -Key 'gsync.msg.recovery.from' -MessageArgs @($Reason)) -Level Warn

    # Alerting webhook on rollback: notify operators when the rollback machinery engages.
    if ((Get-Command Send-GSyncNotification -ErrorAction SilentlyContinue) -and $script:GSyncConfig) {
        try {
            Send-GSyncNotification -Config $script:GSyncConfig -Status "rollback" -Message "gsync rollback initiated ($Reason)" -Data @{ correlationId = [string]$script:GSync.CorrelationId; reason = $Reason } -ErrorAction SilentlyContinue
        } catch { }
    }

    if (Get-Command Invoke-GSyncRollback -ErrorAction SilentlyContinue) {
        try { Invoke-GSyncRollback } catch { Write-GSyncError (Get-LocaleMessage -Key 'gsync.err.rollbackFailed' -MessageArgs @("$_")) }
    }

    if ($SnapshotId -and (Get-Command Restore-SyncSnapshot -ErrorAction SilentlyContinue)) {
        try {
            $restored = Restore-SyncSnapshot -SnapshotId $SnapshotId -SnapshotsDir $SnapshotsDir
            if ($restored) { Write-Log (Get-LocaleMessage -Key 'gsync.msg.recovery.restored' -MessageArgs @($SnapshotId)) -Level Success }
            else { Write-Log (Get-LocaleMessage -Key 'gsync.msg.recovery.snapshotFailed' -MessageArgs @($SnapshotId)) -Level Warn }
        } catch { Write-GSyncError (Get-LocaleMessage -Key 'gsync.err.snapshotRestoreFailed' -MessageArgs @("$_")) }
    }
}

function Save-GSyncStash {
    <#
    .SYNOPSIS
        Stashes a dirty working tree when the configured policy allows it.
    .DESCRIPTION
        The stash policy used to be repeated at each call site, so the safety
        path and the pull path could drift. The policy is owned here;
        Invoke-StashIfDirty owns the git operation and records the stash name
        that Restore-GSyncStash consumes.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][object]$Config
    )
    if (-not $Config.git.stashWhenWorkingTreeDirty) { return }
    $null = Invoke-StashIfDirty
}

function Restore-GSyncStash {
    <#
    .SYNOPSIS
        Restores the stash and stops the sync when git cannot apply it.
    .DESCRIPTION
        Invoke-PopStash returns $false when `git stash pop` leaves conflicts.
        The callers used to ignore that result and continued into `git add -A`,
        which committed the conflict markers. A failed restore is a hard stop:
        the stash entry and the conflicted working tree are preserved so the
        operator can resolve them, then run gsync again.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][object]$Config
    )
    if (-not $Config.git.stashWhenWorkingTreeDirty) { return }
    if (Invoke-PopStash) { return }

    $message = Get-LocaleMessage -Key 'gsync.msg.git.stashPopAborted'
    Write-GSyncError $message
    Send-GSyncNotification -Config $Config -Status 'failure' -Message $message
    Stop-GSyncRun -Code 1
}

function Invoke-EnabledSyncPlugins {
    <#
    .SYNOPSIS
        Runs the sync plugins the operator enabled.
    .DESCRIPTION
        _Sync ships seven plugins (Git, GPG, LFS, Node, Python, Dotnet, Go).
        The plugin gate validated their contract, but the live path never
        registered or executed them, so they were shipped capability that
        never ran.
        A plugin failure is reported and the sync continues - a plugin is
        auxiliary, it must not abort the run.
    #>
    [CmdletBinding()]
    param(
        [object]$Config,
        [string]$WorkingDir
    )
    if (-not (Get-Command Register-Plugins -ErrorAction SilentlyContinue)) { return }
    # plugins.enabled is the master switch. It used to be declared in the
    # config and schema but never read, so setting it to false still ran every
    # plugin. Keep the per-plugin enabled/disabled lists as the fine-grained
    # filter below.
    $pluginsObj = $Config.plugins
    $hasEnabledProp = $false
    if ($pluginsObj -is [System.Collections.IDictionary]) { $hasEnabledProp = $pluginsObj.Contains('enabled') }
    elseif ($pluginsObj) { $hasEnabledProp = ($pluginsObj.PSObject.Properties.Name -contains 'enabled') }
    if ($Config -and $pluginsObj -and $hasEnabledProp -and -not $pluginsObj.enabled) {
        Write-Log (Get-LocaleMessage -Key 'gsync.msg.plugin.disabled') -Level Info
        return
    }
    $pluginRoots = New-Object System.Collections.Generic.List[string]
    $pluginRoot = Join-Path $PSScriptRoot 'Plugins'
    if (Test-Path -LiteralPath $pluginRoot) { $pluginRoots.Add($pluginRoot) }

    $enabled = @(); $disabled = @(); $failurePolicy = 'continue'; $isolation = 'none'; $timeoutSec = 120
    $requireSignature = $false; $trustedKeys = @()
    try {
        if ($Config -and $Config.plugins) {
            if ($null -ne $Config.plugins.enabledPlugins) { $enabled = @($Config.plugins.enabledPlugins) }
            if ($null -ne $Config.plugins.disabledPlugins) { $disabled = @($Config.plugins.disabledPlugins) }
            if ($Config.plugins.pluginPaths) {
                foreach ($extra in @($Config.plugins.pluginPaths)) {
                    $resolved = [string]$extra
                    if ($resolved -match '^\$\{env:([^}]+)\}$') {
                        $resolved = [string][Environment]::GetEnvironmentVariable($Matches[1])
                    }
                    if ($resolved -and (Test-Path -LiteralPath $resolved -PathType Container)) { $pluginRoots.Add($resolved) }
                }
            }
            if ($Config.plugins.failurePolicy) { $failurePolicy = [string]$Config.plugins.failurePolicy }
            if ($Config.plugins.isolation) { $isolation = [string]$Config.plugins.isolation }
            if ($Config.plugins.isolationTimeoutSec) { $timeoutSec = [int]$Config.plugins.isolationTimeoutSec }
            if ($Config.plugins.requireSignature) { $requireSignature = [bool]$Config.plugins.requireSignature }
            if ($Config.plugins.trustedPublicKeys) { $trustedKeys = @($Config.plugins.trustedPublicKeys) }
        }
    } catch { }
    $script:GSyncPluginFailures = 0

    try {
        $null = Register-Plugins -Root $pluginRoots.ToArray() -Enabled $enabled -Disabled $disabled
    } catch {
        Write-Log (Get-LocaleMessage -Key 'gsync.msg.plugin.registrationFailed' -MessageArgs @($_)) -Level Warn
        return
    }
    if (-not (Get-Command Get-RegisteredPlugins -ErrorAction SilentlyContinue)) { return }

    $registered = @(Get-RegisteredPlugins)
    # A signature gate is fail-closed: when required, a plugin without a valid
    # RSA signature is never executed, even if it passed the contract check.
    if ($requireSignature -and (Get-Command Test-GSyncPluginSignatures -ErrorAction SilentlyContinue)) {
        $sigCfg = @{ plugins = @{ trustedPublicKeys = @($trustedKeys) } }
        $sigResult = Test-GSyncPluginSignatures -Plugins $registered -Config $sigCfg -RequireSignature
        foreach ($issue in @($sigResult.Findings)) {
            Write-Log (Get-LocaleMessage -Key 'gsync.msg.plugin.failed' -MessageArgs @('signature', $issue)) -Level Warn
            $script:GSyncPluginFailures++
        }
        if (-not $sigResult.Passed) { $registered = @() }
    }
    $toolVersion = Get-GSyncPluginToolVersion
    $versionCompatible = @()
    foreach ($p in $registered) {
        $compat = Test-GSyncPluginToolVersion -MinToolVersion ([string]$p.MinToolVersion) -MaxToolVersion ([string]$p.MaxToolVersion) -ToolVersion $toolVersion
        if ($compat.Compatible) { $versionCompatible += $p }
        else {
            Write-Log (Get-LocaleMessage -Key 'gsync.msg.plugin.failed' -MessageArgs @($p.Name, $compat.Reason)) -Level Warn
            $script:GSyncPluginFailures++
        }
    }
    $registered = $versionCompatible
    $order = Get-SyncPluginExecutionOrder -Plugins $registered
    foreach ($issue in @($order.Issues)) {
        Write-Log (Get-LocaleMessage -Key 'gsync.msg.plugin.failed' -MessageArgs @('dependency-graph', $issue)) -Level Warn
        $script:GSyncPluginFailures++
    }
    # Per-plugin settings are available to a plugin through an env var, so an
    # external plugin needs no changes to _Sync's config schema to be tunable.
    $prevPluginSettings = $env:GSYNC_PLUGIN_SETTINGS
    try {
        if ($Config -and $Config.plugins -and $Config.plugins.settings) {
            $env:GSYNC_PLUGIN_SETTINGS = $Config.plugins.settings | ConvertTo-Json -Depth 8 -Compress
        }
    } catch { }

    foreach ($p in @($order.Ordered)) {
        $command = 'InvokePluginSync'
        if (-not (Get-Command Invoke-PluginCommand -ErrorAction SilentlyContinue)) { break }
        # Only transport plugins implement the sync contract. Language plugins
        # (Node, Python, Dotnet, Go) satisfy the Flat contract and have no sync
        # action, so calling InvokePluginSync on them only produces noise.
        if (Get-Command Resolve-PluginCommand -ErrorAction SilentlyContinue) {
            $resolved = Resolve-PluginCommand -PluginName $p.Name -CommandName $command
            if (-not $resolved) { continue }
        }
        # Third-party plugins are ALWAYS isolated, even when the operator left
        # plugins.isolation at 'none': they are arbitrary code from outside the
        # tool root and can otherwise read secrets from this process.
        $pluginIsolation = if ($p.External) { 'job' } else { $isolation }
        try {
            $null = Invoke-PluginCommand -PluginName $p.Name -CommandName $command -WorkingDir $WorkingDir -Isolation $pluginIsolation -TimeoutSec $timeoutSec
            Write-Log (Get-LocaleMessage -Key 'gsync.msg.plugin.completed' -MessageArgs @($($p.Name))) -Level Info
        } catch {
            $script:GSyncPluginFailures++
            Write-Log (Get-LocaleMessage -Key 'gsync.msg.plugin.failed' -MessageArgs @($($p.Name), $($_.Exception.Message))) -Level Warn
        }
    }

    # Flat language plugins (Node, Python, Dotnet, Go, ...) satisfy the Flat
    # contract and have no InvokePluginSync action. They are validation-only by
    # default; set plugins.executeLanguagePlugins = true to run their
    # preflight/build/test/lint commands in the live pipeline.
    $executeLanguagePlugins = $false
    try {
        $pluginsObj = $Config.plugins
        $hasLangProp = $false
        if ($pluginsObj -is [System.Collections.IDictionary]) { $hasLangProp = $pluginsObj.Contains('executeLanguagePlugins') }
        elseif ($pluginsObj) { $hasLangProp = ($pluginsObj.PSObject.Properties.Name -contains 'executeLanguagePlugins') }
        if ($Config -and $pluginsObj -and $hasLangProp) {
            $executeLanguagePlugins = [bool]$pluginsObj.executeLanguagePlugins
        }
    } catch { }
    if ($executeLanguagePlugins -and (Get-Command Invoke-PluginCommand -ErrorAction SilentlyContinue)) {
        foreach ($p in @($order.Ordered)) {
            $pluginIsolation = if ($p.External) { 'job' } else { $isolation }
            foreach ($command in @('InvokePluginPreflight', 'InvokePluginBuild', 'InvokePluginTest', 'InvokePluginLint')) {
                if (Get-Command Resolve-PluginCommand -ErrorAction SilentlyContinue) {
                    $resolved = Resolve-PluginCommand -PluginName $p.Name -CommandName $command
                    if (-not $resolved) { continue }
                }
                try {
                    $null = Invoke-PluginCommand -PluginName $p.Name -CommandName $command -ArgumentList @($WorkingDir) -WorkingDir $WorkingDir -Isolation $pluginIsolation -TimeoutSec $timeoutSec
                    Write-Log (Get-LocaleMessage -Key 'gsync.msg.plugin.completed' -MessageArgs @("$($p.Name)/$command")) -Level Info
                } catch {
                    $script:GSyncPluginFailures++
                    Write-Log (Get-LocaleMessage -Key 'gsync.msg.plugin.failed' -MessageArgs @($p.Name, "$command`: $($_.Exception.Message)")) -Level Warn
                }
            }
        }
    }
    $env:GSYNC_PLUGIN_SETTINGS = $prevPluginSettings
    if ($script:GSyncPluginFailures -gt 0 -and $failurePolicy -eq 'block') {
        Write-GSyncError (Get-LocaleMessage -Key 'gsync.msg.plugin.failed' -MessageArgs @($script:GSyncPluginFailures, 'failurePolicy=block'))
        Stop-GSyncRun -Code 1
    }
}

function Start-GSync {
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [switch]$NonInteractive,
        [switch]$Yes,
        [switch]$No,
        [string]$ConfigPath,
        [string]$RepoUrl,
        [string]$RemoteName,
    [switch]$DryRun,
    [switch]$CreateSnapshot,
    [string]$Locale = 'en',
    [string]$CommitMessage = ''
)

    # Emit sync start metric
    if (Get-Command New-SyncMetricCounter -ErrorAction SilentlyContinue) {
        try {
            New-SyncMetricCounter -Name 'gsync_sync_start_total' -Help 'Total sync starts' | Out-Null
            Add-SyncMetric -Name 'gsync_sync_start_total' -Value 1 | Out-Null
        } catch { }
    }

    # Register EventBus subscribers for sync lifecycle events - demonstrates
    # the pub/sub pattern. Subscribers log when lifecycle events fire.
    if (Get-Command Add-BuildEvent -ErrorAction SilentlyContinue) {
        $script:EventConstants = Get-GSyncEventConstants
        Add-BuildEvent -Name $script:EventConstants.SyncStart -Handler {
            param($Data) Write-Log (Get-LocaleMessage -Key 'gsync.event.syncStarted' -MessageArgs @($Data.CorrelationId, $Data.TenantId)) -Level Info
        } -Label 'sync-start-logger'
        Add-BuildEvent -Name $script:EventConstants.SyncComplete -Handler {
            param($Data) Write-Log (Get-LocaleMessage -Key 'gsync.event.syncComplete' -MessageArgs @($Data.CorrelationId, $Data.DurationSec, $Data.Success)) -Level Info
        } -Label 'sync-complete-logger'
        Add-BuildEvent -Name $script:EventConstants.SyncFailed -Handler {
            param($Data) Write-Log (Get-LocaleMessage -Key 'gsync.event.syncFailed' -MessageArgs @($Data.CorrelationId, $Data.ExitCode)) -Level Warn
        } -Label 'sync-failed-logger'
        Add-BuildEvent -Name $script:EventConstants.CommitStarted -Handler {
            param($Data) Write-Log (Get-LocaleMessage -Key 'gsync.event.commitStarted' -MessageArgs @($Data.CorrelationId, $Data.StagedFiles)) -Level Info
        } -Label 'commit-started-logger'
        Add-BuildEvent -Name $script:EventConstants.CommitSuccess -Handler {
            param($Data) Write-Log (Get-LocaleMessage -Key 'gsync.event.commitSuccess' -MessageArgs @($Data.CorrelationId, $Data.Message)) -Level Info
        } -Label 'commit-success-logger'
        Add-BuildEvent -Name $script:EventConstants.CommitFailed -Handler {
            param($Data) Write-Log (Get-LocaleMessage -Key 'gsync.event.commitFailed' -MessageArgs @($Data.CorrelationId, $Data.ExitCode)) -Level Warn
        } -Label 'commit-failed-logger'
        Add-BuildEvent -Name $script:EventConstants.PushStart -Handler {
            param($Data) Write-Log (Get-LocaleMessage -Key 'gsync.event.pushStart' -MessageArgs @($Data.CorrelationId, $Data.RemoteName, $Data.Branch)) -Level Info
        } -Label 'push-start-logger'
        Add-BuildEvent -Name $script:EventConstants.PushComplete -Handler {
            param($Data) Write-Log (Get-LocaleMessage -Key 'gsync.event.pushComplete' -MessageArgs @($Data.CorrelationId, $Data.Success)) -Level Info
        } -Label 'push-complete-logger'
    }

    # Run state. The CorrelationId, TenantId, SessionId and the state/log
    # paths come from the Core SyncContext (New-SyncContext) - the module
    # that owns tenant isolation and the state file. It used to be imported
    # and never called: the live path minted its own correlation id and used
    # a fixed ".gsync.log" for every tenant, so two tenants on one machine
    # wrote to the same log and the same state file. The context is created
    # before the config is loaded (it needs the config for the tenant id),
    # so it is created with the default tenant here and re-keyed below once
    # the config is known.
    $ctx = $null
    try { if (Get-Command New-SyncContext -ErrorAction SilentlyContinue) { $ctx = New-SyncContext -ScriptRoot $moduleRoot } } catch { $ctx = $null }
    $correlationId = if ($ctx -and $ctx.CorrelationId) { [string]$ctx.CorrelationId } else { [guid]::NewGuid().ToString('N').Substring(0,12) }
    $script:GSync = @{
        NonInteractive  = $NonInteractive
        Yes             = $Yes
        No              = $No
        StartTime       = Get-Date
        CorrelationId   = $correlationId
        TenantId        = if ($ctx) { [string]$ctx.TenantId } else { 'default' }
        SessionId       = if ($ctx) { [string]$ctx.SessionId } else { [guid]::NewGuid().ToString() }
        Context         = $ctx
    }
    $global:GSync = $script:GSync
    $script:GSyncOutcomeRecorded = $false
    $script:GSyncConfig = $null
    $script:GSyncSpanId = $null
    if (Get-Command Start-SyncSpan -ErrorAction SilentlyContinue) {
        try {
            $span = Start-SyncSpan -Name 'gsync.sync' -Kind internal -Attributes @{ tenant = [string]$script:GSync.TenantId; correlationId = [string]$correlationId }
            if ($span -and $span.spanId) { $script:GSyncSpanId = [string]$span.spanId }
        } catch { }
    }

    # Emit sync start event on the EventBus
    if (Get-Command Send-BuildEvent -ErrorAction SilentlyContinue) {
        $script:EventConstants = Get-GSyncEventConstants
        Send-BuildEvent -Name $script:EventConstants.SyncStart -Data @{
            CorrelationId = $script:GSync.CorrelationId
            TenantId      = $script:GSync.TenantId
            SessionId     = $script:GSync.SessionId
            Locale        = $Locale
            DryRun        = [bool]$DryRun
            StartTime     = $script:GSync.StartTime
        } -Source 'gsync'
    }
    # The module lives in Modules/, not at the tool root. The previous path
    # ('$PSScriptRoot\Locale.psm1') did not exist, so the Test-Path guard
    # always failed, Set-CurrentLocale was never called and the -Locale
    # switch was inert. The module is now in the import registry too, so the
    # lazy import below only has to run when the registry load did not
    # provide the command.
    try {
        if (-not (Get-Command Set-CurrentLocale -ErrorAction SilentlyContinue)) {
            $localeModule = Join-Path $modulesDir 'Locale.psm1'
            if (Test-Path -LiteralPath $localeModule) {
                Import-Module $localeModule -Force -ErrorAction SilentlyContinue
            }
        }
        if (Get-Command Set-CurrentLocale -ErrorAction SilentlyContinue) { Set-CurrentLocale -Locale $Locale }
    } catch { }

    # Auto-install git hooks when enabled in config. The launcher+body pair is
    # written to .git/hooks so every commit/push runs gsync validation.
    if ($cfg -and $cfg.hooks -and $cfg.hooks.preCommit -and $cfg.hooks.preCommit.Count -gt 0) {
        try {
            if (Get-Command Install-GSyncHooks -ErrorAction SilentlyContinue) {
                Install-GSyncHooks -RepoPath (Get-Location) -HookTypes @($cfg.hooks.preCommit)
                Write-Host (Get-LocaleMessage -Key 'gsync.event.hookInstalled' -MessageArgs @($cfg.hooks.preCommit -join ',')) -ForegroundColor Green
            }
        } catch { Write-Debug (Get-LocaleMessage -Key 'gsync.event.hookInstallFailed' -MessageArgs @($_)) }
    }

    if ($Yes -and $No) {
        Write-GSyncError (Get-LocaleMessage -Key 'gsync.msg.cli.yesAndNo')
        Stop-GSyncRun -Code 1
    }

    # Initialize logging
    $logFile = Join-Path $moduleRoot ".gsync.log"
    Start-Log -Path $logFile -Level "Info"

    # Load config
    # Validate the config against its schema BEFORE converting to a hashtable:
    # Test-GSyncConfig existed but was never invoked, so a malformed config
    # sailed through and broke later with a cryptic error. Fail-closed here.
    $cfgPathForValidation = $ConfigPath
    if (-not (Test-Path -LiteralPath $cfgPathForValidation -PathType Leaf)) {
        $cfgPathForValidation = Join-Path $moduleRoot 'gsync.config.json'
    }
    if (Test-Path -LiteralPath $cfgPathForValidation -PathType Leaf) {
        try {
            $rawCfg = Get-Content -LiteralPath $cfgPathForValidation -Raw -Encoding UTF8 | ConvertFrom-Json -ErrorAction Stop
            if (-not (Test-GSyncConfig -Config $rawCfg)) {
                Write-GSyncError (Get-LocaleMessage -Key 'gsync.err.configValidationFailed')
                Stop-GSyncRun -Code 1
            }
        } catch {
            Write-GSyncError (Get-LocaleMessage -Key 'gsync.err.configParseError' -MessageArgs @($_.Exception.Message))
            Stop-GSyncRun -Code 1
        }
    }
    $cfg = Import-Config -Path $ConfigPath
    if (-not $cfg) { Stop-GSyncRun -Code 1 }
    $script:GSyncConfig = $cfg

    if ((Get-Command Import-EnterpriseAdapters -ErrorAction SilentlyContinue) -and $cfg.enterprise -and $cfg.enterprise.adapterPath) {
        Import-EnterpriseAdapters -AdditionalPath @($cfg.enterprise.adapterPath)
    }

    if ((Get-Command Import-ApiRoutesFromConfig -ErrorAction SilentlyContinue) -and $cfg.enterprise -and $cfg.enterprise.api -and $cfg.enterprise.api.enabled) {
        Import-ApiRoutesFromConfig -Config $cfg
    }

    # Enterprise controls are opt-in: with enterprise.enabled=false this is a
    # no-op and existing installs behave exactly as before.
    if (Get-Command Test-GSyncEnterprisePermission -ErrorAction SilentlyContinue) {
        $allowed = Test-GSyncEnterprisePermission -Config $cfg -Action 'sync:run'
        if (-not $allowed) {
            Write-GSyncError (Get-LocaleMessage -Key 'gsync.err.enterpriseDenied')
            Send-GSyncNotification -Config $cfg -Status "failure" -Message "Enterprise RBAC denied sync:run"
            Stop-GSyncRun -Code 1
        }
    }

    # Re-key the context with the resolved config so the tenant id, the
    # tenant-scoped state file and the tenant-scoped log file are the real
    # ones. The first context (created before the config was known) carried
    # the default tenant, which is what made every tenant share one log.
    if (Get-Command New-SyncContext -ErrorAction SilentlyContinue) {
        try {
            $ctx2 = New-SyncContext -ScriptRoot $moduleRoot -Config $cfg
            if ($ctx2) {
                $script:GSync.Context = $ctx2
                $script:GSync.TenantId = [string]$ctx2.TenantId
                $script:GSync.SessionId = [string]$ctx2.SessionId
                $global:GSync = $script:GSync
                # The log file follows the tenant when the context owns one.
                $tenantLog = [string]$ctx2.LogFilePath
                if (-not [string]::IsNullOrWhiteSpace($tenantLog) -and (Test-Path -LiteralPath (Split-Path -Parent $tenantLog) -PathType Container)) {
                    Start-Log -Path $tenantLog -Level "Info"
                }
            }
        } catch { }
    }

    # DI container: register the core services so modules resolve dependencies
    # through the container instead of reaching for globals. Previously the
    # container existed but nothing registered anything, so it was dead code.
    # Best-effort: a registration failure must never abort the sync.
    if (Get-Command Register-GSyncService -ErrorAction SilentlyContinue) {
        try {
            if (-not (Test-GSyncServiceRegistered -Name 'Config')) {
                Register-GSyncService -Name 'Config' -Factory { $cfg } -Scope Singleton
            }
            if (-not (Test-GSyncServiceRegistered -Name 'Logger')) {
                Register-GSyncService -Name 'Logger' -Factory { (Get-Command Write-GSyncError -ErrorAction SilentlyContinue) } -Scope Singleton
            }
        } catch { }
    }

    Show-Header
    Initialize-SshKey

    # Pre-sync steps run before any repository state is touched. They are
    # best-effort unless the operator opts in with steps.failOnError.
    $preSyncStepResults = @(Invoke-SyncSteps -Config $cfg -Phase 'pre-sync' -Project (Get-Location).Path -ConfigPath $ConfigPath -DryRun:$DryRun)
    if ($cfg.steps -and $cfg.steps.failOnError -and @($preSyncStepResults | Where-Object { $_.Status -eq 'error' }).Count -gt 0) {
        Write-GSyncError (Get-LocaleMessage -Key 'gsync.msg.steps.failed' -MessageArgs @('pre-sync', 'steps.failOnError=true'))
        Stop-GSyncRun -Code 1
    }
    $null = Invoke-SyncPipelinePhase -Phase 'pre-sync' -Context @{
        Phase = 'pre-sync'; Project = (Get-Location).Path; Config = $cfg; ConfigPath = $ConfigPath; DryRun = [bool]$DryRun
        CorrelationId = $script:GSync.CorrelationId; TenantId = $script:GSync.TenantId
    }

    # Smart .gitignore. The SmartGitignore module ships per-project-type
    # ignore rules (dotnet/node/python/java templates) and a security rule
    # set, and the live path never called it: the only .gitignore writer in
    # production was the inline block in gsync.ps1, which writes the
    # platform's own patterns. The smart rules were shipped capability that
    # could never run. Call the owner now.
    if (Get-Command Update-SmartGitignore -ErrorAction SilentlyContinue) {
        try {
            $gitignoreCfg = [PSCustomObject]@{
                gitignore = [PSCustomObject]@{
                    enabled    = $true
                    rulesToAdd = @()
                }
                security   = [PSCustomObject]@{
                    secretPatterns = @()
                }
            }
            if ($cfg -and $cfg.gitignore) {
                if ($null -ne $cfg.gitignore.enabled) { $gitignoreCfg.gitignore.enabled = [bool]$cfg.gitignore.enabled }
                if ($cfg.gitignore.rulesToAdd) { $gitignoreCfg.gitignore.rulesToAdd = @($cfg.gitignore.rulesToAdd) }
            }
            if ($cfg -and $cfg.security -and $cfg.security.secretPatterns) {
                $gitignoreCfg.security.secretPatterns = @($cfg.security.secretPatterns)
            }
            Update-SmartGitignore -Config $gitignoreCfg -WorkingDir (Get-Location).Path
        } catch { }
    }

    # Dependency pre-flight. The DependencyChecker module shipped a
    # capability (verify git / ssh / gpg / lfs before syncing) that the live
    # path never called, so a machine without git or without SSH discovered
    # it only when the sync was already half-done. Fail fast, before any
    # repository state is touched.
    if (Get-Command Test-GSyncDependency -ErrorAction SilentlyContinue) {
        try {
            $depReport = @(Get-GSyncDependencyReport -Config $cfg -WorkingDir (Get-Location).Path)
            foreach ($d in $depReport) {
                if ($d.Passed) { continue }
                if ($d.Required) {
                    Write-GSyncError (Get-LocaleMessage -Key 'gsync.msg.dependency.failed' -MessageArgs @($d.Name, $d.Message))
                } else {
                    Write-Log (Get-LocaleMessage -Key 'gsync.msg.dependency.warning' -MessageArgs @($d.Name, $d.Message)) -Level Warn
                }
            }
            if (-not (Test-GSyncDependency -Config $cfg -WorkingDir (Get-Location).Path)) {
                Write-GSyncError (Get-LocaleMessage -Key 'gsync.msg.dependency.requiredMissing')
                Stop-GSyncRun -Code 1
            }
        } catch { }
    }

    # Check git version
    if (-not (Test-GitVersion -Minimum "2.20")) {
        Write-Log (Get-LocaleMessage -Key 'gsync.msg.git.versionTooOld') -Level Warn
    }

    # Check Git environment.
    # Every git operation targets the project directory explicitly. The
    # project is the directory the tool was pointed at; the git state must
    # go THERE and never appear outside the project.
    $projectDir = (Get-Location).Path
    if (-not (Test-GitRepository -Path $projectDir)) {
        if (-not (Test-GitProjectRoot -Path $projectDir)) {
            Write-GSyncError (Get-LocaleMessage -Key 'gsync.err.notProjectRoot' -MessageArgs @($projectDir))
            Stop-GSyncRun -Code 1
        }
        Write-Log (Get-LocaleMessage -Key 'gsync.msg.git.notARepo') -Level Warn
        if (-not (Confirm-YesNo (Get-LocaleMessage -Key 'gsync.confirm.initializeOverwrite') -Default "n")) {
            Write-Log (Get-LocaleMessage -Key 'gsync.msg.git.aborted') -Level Error
            Stop-GSyncRun -Code 1
        }
        $repoUrl = if (-not [string]::IsNullOrWhiteSpace($RepoUrl)) { $RepoUrl }
                   elseif (-not (Test-InteractiveSession)) { Write-Log (Get-LocaleMessage -Key 'gsync.msg.git.needRepoUrl') -Level Error; Stop-GSyncRun -Code 1 }
                   else { Read-Host (Get-LocaleMessage -Key 'gsync.prompt.enterUrl') }
        $initOk = Initialize-GitRepository -RepoUrl $repoUrl -Path $projectDir
        if (-not $initOk) { Stop-GSyncRun -Code 1 }
    }

    # Release lock if any
    # Clearing .git/index.lock deletes a file, so it is a mutating action and
    # must not happen in a dry run.
    if ($DryRun) {
        Write-Log (Get-LocaleMessage -Key 'gsync.msg.dryRun.skipLock') -Level Info
    } else {
        Clear-GitLock -Path $projectDir
    }

    # Handle incomplete rebase/merge
    $inProgress = Get-GitConflictType
    if ($inProgress) {
        Write-Log (Get-LocaleMessage -Key 'gsync.msg.git.incompleteState' -MessageArgs @($inProgress)) -Level Warn
        if (Confirm-YesNo (Get-LocaleMessage -Key 'gsync.confirm.abortInProgress' -MessageArgs @($inProgress)) -Default "y") {
            Invoke-GitAbort -ConflictType $inProgress
        } else {
            Invoke-GitConflictHandler -ConflictType $inProgress
            Stop-GSyncRun -Code 1
        }
    }

    # Get branch information
    $localBranch = Get-CurrentBranch -Config $cfg
    $remoteName = if ($RemoteName) { $RemoteName } else { [string]$cfg.git.remoteName }
    $upstream = Get-UpstreamBranch -RemoteName $remoteName -LocalBranch $localBranch
    $remoteExists = Test-RemoteBranch -RemoteName $remoteName -Branch $upstream

    Write-SubLog (Get-LocaleMessage -Key 'gsync.msg.step.localBranch') $localBranch (Resolve-SafeColor -ColorName 'Info' -Fallback 'Cyan')
    Write-SubLog (Get-LocaleMessage -Key 'gsync.msg.step.remoteTracking') "$remoteName/$upstream" (Resolve-SafeColor -ColorName 'Gray' -Fallback 'DarkGray')
    if (-not $remoteExists) {
        Write-SubLog (Get-LocaleMessage -Key 'gsync.msg.step.remoteBranch') "Does not exist — will be created on push" (Resolve-SafeColor -ColorName 'Warn' -Fallback 'Yellow')
    }

    # Step 1: .gitignore & cleanup
    Write-StepTitle (Get-LocaleMessage -Key 'gsync.step.protectCleanup')
    if ($cfg.gitignore.enabled) {
        if ($DryRun) {
            Write-Log (Get-LocaleMessage -Key 'gsync.msg.dryRun.skipGitignore') -Level Info
        } else {
            Update-Gitignore -Rules $cfg.gitignore.rulesToAdd -WorkingDir (Get-Location).Path
        }
    }
    if ($cfg.junkCleanup.enabled) {
        Remove-JunkFiles -Patterns $cfg.junkCleanup.patterns -RestrictDirs $cfg.junkCleanup.restrictToDirs -Confirm:$cfg.junkCleanup.confirmBeforeDelete -DryRun:$DryRun
    }

    # Step 2: Detect large files
    if ($cfg.largeFiles.enabled) {
        $thresholdMB = 50
        if ($cfg.largeFiles.thresholdMB) { $thresholdMB = [double]$cfg.largeFiles.thresholdMB }
        elseif ($cfg.ui.largeFileThresholdMB) { $thresholdMB = [double]$cfg.ui.largeFileThresholdMB }
        $excludeDirs = @($cfg.largeFiles.excludeDirs) + @('.git','node_modules','.gbuildcache','.sync_snapshots','logs')
        $largeFiles = Find-LargeFiles -ThresholdMB $thresholdMB -ExcludeDirs $excludeDirs
        if ($largeFiles.Count -gt 0) {
            Show-LargeFiles -Files $largeFiles -MaxDisplay 25
            # A dry run reports and stops; it must never abort the preview.
            if (-not $DryRun -and -not (Confirm-YesNo (Get-LocaleMessage -Key 'gsync.confirm.continue') -Default "n")) { Stop-GSyncRun -Code 1 }
        }
    }

    # Step 3: Fetch and analyze ahead/behind
    Write-StepTitle (Get-LocaleMessage -Key 'gsync.step.changeAnalysis')
    Write-Progress -Activity "Fetching from remote..." -Status "Connecting to $remoteName"
    $fetchResult = Invoke-GitFetch -RemoteName $remoteName -Retry $cfg.git.retryCount
    Write-Progress -Activity "Fetching from remote..." -Completed
    if (-not $fetchResult) { Stop-GSyncRun -Code 1 }

    $commitsAhead, $commitsBehind = Get-AheadBehind -LocalBranch $localBranch -RemoteBranch "$remoteName/$upstream"
    Write-SubLog (Get-LocaleMessage -Key 'gsync.msg.step.localAhead') "$commitsAhead commit(s)" $(if ($commitsAhead -gt 0) { (Resolve-SafeColor -ColorName 'Warn' -Fallback 'Yellow') } else { (Resolve-SafeColor -ColorName 'Succ' -Fallback 'Green') })
    Write-SubLog (Get-LocaleMessage -Key 'gsync.msg.step.remoteBehind') "$commitsBehind commit(s)" $(if ($commitsBehind -gt 0) { (Resolve-SafeColor -ColorName 'Warn' -Fallback 'Yellow') } else { (Resolve-SafeColor -ColorName 'Succ' -Fallback 'Green') })
    $null = Invoke-SyncPipelinePhase -Phase 'post-fetch' -Context @{
        Phase = 'post-fetch'; Project = (Get-Location).Path; Config = $cfg; ConfigPath = $ConfigPath; DryRun = [bool]$DryRun
        CorrelationId = $script:GSync.CorrelationId; TenantId = $script:GSync.TenantId
        LocalBranch = $localBranch; RemoteName = $remoteName; Upstream = $upstream
        CommitsAhead = $commitsAhead; CommitsBehind = $commitsBehind
    }

    # Safety: compare quality when diverged before mutating
    $script:GSyncPreferredLocalForcePush = $false
    try {
        if ($commitsAhead -gt 0 -and $commitsBehind -gt 0 -and (Get-Command Compare-GitSyncSides -ErrorAction SilentlyContinue)) {
            Write-StepTitle (Get-LocaleMessage -Key 'gsync.step.syncSafety')
            $decision = Compare-GitSyncSides -LocalRef HEAD -RemoteRef "$remoteName/$upstream" -RepoRoot (Get-Location).Path
            if ($decision) {
                Write-Log ((Get-LocaleMessage -Key 'gsync.msg.quality.decision' -MessageArgs @([string]$decision.Recommendation, [string]$decision.Reason))) -Level Info
                if ($decision.Recommendation -eq 'prefer-remote') {
                    Save-GSyncStash -Config $cfg
                    if (Get-Command New-SyncSnapshot -ErrorAction SilentlyContinue) { try { $snapDir = Join-Path $moduleRoot '.sync_snapshots'; $null = New-SyncSnapshot -Label "pre-remote-prefer-$localBranch" -SnapshotsDir $snapDir } catch { } }
                    if ($DryRun) {
                        # git reset --hard discards the working tree. A dry run
                        # must not destroy local work.
                        Write-Log (Get-LocaleMessage -Key 'gsync.msg.dryRun.skipReset' -MessageArgs @("$remoteName/$upstream")) -Level Info
                    } else {
                        # A destructive reset must be an explicit operator
                        # decision, not an automatic side effect of a quality
                        # heuristic. Default is refusal with a clear message.
                        $allowReset = $false
                        try {
                            if ($cfg.git -and $cfg.git.safety -and $cfg.git.safety.allowPreferRemoteReset) { $allowReset = $true }
                        } catch { }
                        if (-not $allowReset) {
                            Write-GSyncError (Get-LocaleMessage -Key 'gsync.err.preferRemoteBlocked')
                            Send-GSyncNotification -Config $cfg -Status "failure" -Message "Prefer-remote reset blocked by policy"
                            Restore-GSyncStash -Config $cfg
                            Stop-GSyncRun -Code 1
                        }
                        $null = & git reset --hard "$remoteName/$upstream" 2>&1
                        if ($LASTEXITCODE -ne 0) { Write-GSyncError (Get-LocaleMessage -Key 'gsync.err.remotePreferResetFailed'); Stop-GSyncRun -Code 1 }
                    }
                    Restore-GSyncStash -Config $cfg
                    Write-SubLog (Get-LocaleMessage -Key 'gsync.msg.step.safety') "Local fast-forwarded to higher-quality remote side" (Resolve-SafeColor -ColorName 'Warn' -Fallback 'Yellow')
                } elseif ($decision.Recommendation -eq 'prefer-local') {
                    Write-Log (Get-LocaleMessage -Key 'gsync.msg.safety.forcePush') -Level Info
                    $script:GSyncPreferredLocalForcePush = $true
                } elseif ($decision.Relationship -eq 'Diverged') {
                    Write-GSyncError (Get-LocaleMessage -Key 'gsync.err.divergedQualityWinner')
                    Send-GSyncNotification -Config $cfg -Status "failure" -Message "Quality tie on diverged sync - manual review"
                    Restore-GSyncStash -Config $cfg
                    Stop-GSyncRun -Code 1
                }
            }
        }
    } catch { Write-Log (Get-LocaleMessage -Key 'gsync.msg.safety.skipped' -MessageArgs @($_)) -Level Debug }

    # Step 4: Pull if needed (with retry)
    if ($commitsBehind -gt 0) {
        Write-Log (Get-LocaleMessage -Key 'gsync.msg.git.remoteAhead' -MessageArgs @($commitsBehind)) -Level Warn
        $policy = [string]$cfg.git.pullConflictPolicy
        $shouldPull = switch ($policy) {
            "always" { $true }
            "never" { $false }
            "ask" { Confirm-YesNo (Get-LocaleMessage -Key 'gsync.confirm.pullNewCode') -Default "y" }
            default { Confirm-YesNo (Get-LocaleMessage -Key 'gsync.confirm.pullNewCode') -Default "y" }
        }
        if ($shouldPull) {
            Save-GSyncStash -Config $cfg
            Write-Progress -Activity "Pulling from remote..." -Status "Fetching changes"
            if ($DryRun) {
                # Pull rewrites the working tree. A dry run only reports.
                Write-Progress -Activity "Pulling from remote..." -Completed
                Write-Log (Get-LocaleMessage -Key 'gsync.msg.dryRun.skipPull' -MessageArgs @("$remoteName/$upstream")) -Level Info
                $pullSuccess = $true
            } else {
                $pullSuccess = Invoke-GitPull -RemoteName $remoteName -Branch $upstream -Retry $cfg.git.retryCount
            }
            Write-Progress -Activity "Pulling from remote..." -Completed
            if (-not $pullSuccess) {
                Restore-GSyncStash -Config $cfg
                Invoke-GitConflictHandler
                Invoke-GSyncFailureRecovery -Reason 'git pull failed'
                Stop-GSyncRun -Code 1
            }
            Restore-GSyncStash -Config $cfg
            Write-SubLog (Get-LocaleMessage -Key 'gsync.msg.step.pull') "Success" (Resolve-SafeColor -ColorName 'Succ' -Fallback 'Green')
        } else {
            Write-SubLog (Get-LocaleMessage -Key 'gsync.msg.step.pull') "Skipped" (Resolve-SafeColor -ColorName 'Gray' -Fallback 'DarkGray')
        }
    }

    # Step 5: Check local changes
    $status = Get-GitStatus
    if ($status.Count -eq 0) {
        if ($commitsAhead -gt 0) {
            Write-StepTitle (Get-LocaleMessage -Key 'gsync.step.deployPendingCommits')
            Write-Log (Get-LocaleMessage -Key 'gsync.msg.git.pendingCommits' -MessageArgs @($commitsAhead)) -Level Info
            if ($DryRun) {
                Write-Log (Get-LocaleMessage -Key 'gsync.msg.dryRun.skipPendingPush' -MessageArgs @($commitsAhead)) -Level Info
                $script:GSync.EndTime = Get-Date
                Stop-Log
                Clear-GSyncRollbackStack
                Stop-GSyncRun -Code 0
            }
            $pushSuccess = if ($script:GSyncPreferredLocalForcePush) { & git push --force-with-lease $remoteName $localBranch; ($LASTEXITCODE -eq 0) }
                    else { Invoke-GitPush -RemoteName $remoteName -Branch $localBranch -Upstream $upstream -RemoteExists $remoteExists -Retry $cfg.git.retryCount }
            if (-not $pushSuccess) {
                Write-GSyncError (Get-LocaleMessage -Key 'gsync.err.pushFailed')
                Send-GSyncNotification -Config $cfg -Status "failure" -Message "Push failed"
                Restore-GSyncStash -Config $cfg
                Invoke-GSyncFailureRecovery -Reason 'push of pending commits failed'
                Stop-GSyncRun -Code 1
            }
            Write-SubLog (Get-LocaleMessage -Key 'gsync.msg.step.push') "Success" (Resolve-SafeColor -ColorName 'Succ' -Fallback 'Green')
            $script:GSync.EndTime = Get-Date
            Send-GSyncNotification -Config $cfg -Status "success" -Message "Deployed pending local commits"
            Stop-Log
            Clear-GSyncRollbackStack
            Stop-GSyncRun -Code 0
        }
        Write-StepTitle (Get-LocaleMessage -Key 'gsync.step.complete')
        Write-Host (Get-LocaleMessage -Key 'gsync.msg.git.alreadySynced') -ForegroundColor (Resolve-SafeColor -ColorName 'Succ' -Fallback 'Green')
        Send-GSyncNotification -Config $cfg -Status "success" -Message "No local changes"
        Stop-Log
        Stop-GSyncRun -Code 0
    }
    # Step 6: Detect sensitive files
    Write-StepTitle (Get-LocaleMessage -Key 'gsync.step.localChanges')
    $blocked = Test-SensitiveFiles -Status ($status -join "`n") -Config $cfg
    if ($blocked.Count -gt 0) {
        Write-Log (Get-LocaleMessage -Key 'gsync.msg.git.blocked' -MessageArgs @($($blocked.Count))) -Level Error
        $blocked | ForEach-Object { Write-Host "   · $_" -ForegroundColor (Resolve-SafeColor -ColorName 'Err' -Fallback 'Red') }
        Write-Log (Get-LocaleMessage -Key 'gsync.msg.git.unblockHint') -Level Warn
        Send-GSyncNotification -Config $cfg -Status "failure" -Message "Sensitive files blocked"
        Stop-GSyncRun -Code 1
    }

    # Step 7: Commit
    if ($DryRun) {
        Write-Log (Get-LocaleMessage -Key 'gsync.msg.dryRun.skipCommit') -Level Info
        Stop-Log
        Stop-GSyncRun -Code 0
    }

    # Opt-in working-tree snapshot: only created when -CreateSnapshot is used.
    # A failed pre-commit hook must NOT destroy the operator's uncommitted
    # changes — snapshot restore is manual, never automatic.
    $script:GSyncSnapshotId = $null
    $script:GSyncSnapshotDir = Join-Path $moduleRoot '.sync_snapshots'
    if ($CreateSnapshot -and (Get-Command New-SyncSnapshot -ErrorAction SilentlyContinue)) {
        try {
            $snap = New-SyncSnapshot -Label 'pre-commit' -SnapshotsDir $script:GSyncSnapshotDir
            if ($snap -and $snap.Id) {
                $script:GSyncSnapshotId = $snap.Id
                $msg = Format-Message -Category Rollback -Key SnapshotCreated -Arguments @($snap.Id, $snap.Label)
                Write-Host $msg -ForegroundColor Cyan
            }
        } catch {
            $msg = Format-Message -Category Rollback -Key SnapshotFailed -Arguments @($_)
            Write-Log $msg -Level Warn
        }
    }

    $null = Invoke-SyncPipelinePhase -Phase 'pre-commit' -Context @{
        Phase = 'pre-commit'; Project = (Get-Location).Path; Config = $cfg; ConfigPath = $ConfigPath; DryRun = [bool]$DryRun
        CorrelationId = $script:GSync.CorrelationId; TenantId = $script:GSync.TenantId
        LocalBranch = $localBranch; RemoteName = $remoteName; Upstream = $upstream
    }

    # The shipped plugins (Git, GPG, LFS, Node, Python, Dotnet, Go) run here,
    # between the pull and the commit.
    Invoke-EnabledSyncPlugins -Config $cfg -WorkingDir (Get-Location).Path
    $preCommitStepResults = @(Invoke-SyncSteps -Config $cfg -Phase 'pre-commit' -Project (Get-Location).Path -ConfigPath $ConfigPath -DryRun:$DryRun)
    if ($cfg.steps -and $cfg.steps.failOnError -and @($preCommitStepResults | Where-Object { $_.Status -eq 'error' }).Count -gt 0) {
        Write-GSyncError (Get-LocaleMessage -Key 'gsync.msg.steps.failed' -MessageArgs @('pre-commit', 'steps.failOnError=true'))
        Stop-GSyncRun -Code 1
    }

    if (-not (Confirm-YesNo (Get-LocaleMessage -Key 'gsync.confirm.commitChanges') -Default "y")) {
        Write-SubLog (Get-LocaleMessage -Key 'gsync.msg.step.commit') "Skipped" (Resolve-SafeColor -ColorName 'Gray' -Fallback 'DarkGray')
        Stop-Log
        Stop-GSyncRun -Code 0
    }

    & git add -A
    if ($LASTEXITCODE -ne 0) { Write-GSyncError (Get-LocaleMessage -Key 'gsync.strategy.addFailed'); Invoke-GSyncFailureRecovery -Reason 'git add failed'; Stop-GSyncRun -Code 1 }

    if ($cfg.artifactUnstage.enabled) {
        Undo-Artifacts -Patterns $cfg.artifactUnstage.patterns -ExtraPatterns $cfg.artifactUnstage.extraPatterns
    }

    $staged = & git diff --cached --name-only
    if ($staged.Count -eq 0) {
        Write-Host (Get-LocaleMessage -Key 'gsync.msg.git.noFilesRemaining') -ForegroundColor (Resolve-SafeColor -ColorName 'Succ' -Fallback 'Green')
        Stop-Log
        Stop-GSyncRun -Code 0
    }

    $aiEnabled = $false
    $aiLocale = 'en'
    if (-not (Get-Command New-AiCommitSummary -ErrorAction SilentlyContinue)) {
        # The module lives in Modules/, NOT in the tool root. The old path
        # (Join-Path $PSScriptRoot 'AiCommit.psm1') never existed, so the
        # Test-Path guard always failed, the AI commit module was never
        # loaded, and the feature silently fell back to the plain commit
        # message. The path now comes from the same $modulesDir every other
        # module uses.
        $aiPath = Join-Path $modulesDir 'AiCommit.psm1'
        if (Test-Path -LiteralPath $aiPath) { Import-Module $aiPath -Force -DisableNameChecking -Scope Global -ErrorAction SilentlyContinue }
    }
    # AI commit is ON by default when the module is available: it degrades to
    # a deterministic heuristic when no provider (GitHub Models / Ollama) is
    # reachable, so it never makes a commit worse. An explicit
    # autoCommit.ai.enabled = false in the config opts out.
    $explicitlyDisabled = $false
    try {
        if ($cfg.autoCommit -and $cfg.autoCommit.ai -and ($cfg.autoCommit.ai.PSObject.Properties.Name -contains 'enabled') -and -not $cfg.autoCommit.ai.enabled) {
            $explicitlyDisabled = $true
        }
        if ($cfg.autoCommit -and $cfg.autoCommit.ai -and $cfg.autoCommit.ai.locale) { $aiLocale = [string]$cfg.autoCommit.ai.locale }
    } catch { }
    if (-not $explicitlyDisabled -and (Get-Command New-AiCommitSummary -ErrorAction SilentlyContinue)) {
        $aiEnabled = $true
        if ([string]::IsNullOrWhiteSpace($aiLocale)) { $aiLocale = 'en' }
    }
    # AI commit is prioritised: try it first. Only when it fails/returns
    # empty do we fall back to the custom message (if supplied) and then the
    # deterministic heuristic.
    $suggestion = $null
    if ($aiEnabled -and (Get-Command New-AiCommitSummary -ErrorAction SilentlyContinue)) {
        try { $suggestion = New-AiCommitSummary -ChangedFiles @($staged) -Locale $aiLocale -Config $cfg } catch { $suggestion = $null }
    }
    if ([string]::IsNullOrWhiteSpace($suggestion)) {
        if (-not [string]::IsNullOrWhiteSpace($CommitMessage)) {
            $suggestion = $CommitMessage
        } else {
            $suggestion = New-CommitMessageSuggestion -StagedFiles $staged
        }
    }
    if ([string]::IsNullOrWhiteSpace($msg)) {
        if (-not (Test-InteractiveSession)) {
            $msg = $suggestion
        } else {
            $inp = Read-Host (Get-LocaleMessage -Key 'gsync.prompt.commitMessage' -MessageArgs @($suggestion))
            $msg = if ([string]::IsNullOrWhiteSpace($inp)) { $suggestion } else { $inp }
        }
    }
    if ($PSCmdlet.ShouldProcess("local repository", "Commit changes")) {
        if (Get-Command Send-BuildEvent -ErrorAction SilentlyContinue) {
            Send-BuildEvent -Name $script:EventConstants.CommitStarted -Data @{
                CorrelationId = $script:GSync.CorrelationId
                StagedFiles   = @($staged | Measure-Object).Count
                CommitMessage = $msg
            } -Source 'gsync'
        }
        & git commit -m "$msg"
        if ($LASTEXITCODE -ne 0) {
            if (Get-Command Send-BuildEvent -ErrorAction SilentlyContinue) {
                Send-BuildEvent -Name $script:EventConstants.CommitFailed -Data @{
                    CorrelationId = $script:GSync.CorrelationId
                    ExitCode      = $LASTEXITCODE
                } -Source 'gsync'
            }
            Write-GSyncError (Get-LocaleMessage -Key 'gsync.strategy.commitFailed'); Invoke-GSyncFailureRecovery -Reason 'git commit failed'; Stop-GSyncRun -Code 1
        }
        if (Get-Command Send-BuildEvent -ErrorAction SilentlyContinue) {
            Send-BuildEvent -Name $script:EventConstants.CommitSuccess -Data @{
                CorrelationId = $script:GSync.CorrelationId
                Message       = $msg
            } -Source 'gsync'
        }
        Write-SubLog (Get-LocaleMessage -Key 'gsync.msg.step.commit') "Success" (Resolve-SafeColor -ColorName 'Succ' -Fallback 'Green')
    }
    $null = Invoke-SyncPipelinePhase -Phase 'post-commit' -Context @{
        Phase = 'post-commit'; Project = (Get-Location).Path; Config = $cfg; ConfigPath = $ConfigPath; DryRun = [bool]$DryRun
        CorrelationId = $script:GSync.CorrelationId; TenantId = $script:GSync.TenantId
        LocalBranch = $localBranch; RemoteName = $remoteName; Upstream = $upstream
    }

    # Step 8: Push (retry, force-with-lease)
    $null = Invoke-SyncPipelinePhase -Phase 'pre-push' -Context @{
        Phase = 'pre-push'; Project = (Get-Location).Path; Config = $cfg; ConfigPath = $ConfigPath; DryRun = [bool]$DryRun
        CorrelationId = $script:GSync.CorrelationId; TenantId = $script:GSync.TenantId
        LocalBranch = $localBranch; RemoteName = $remoteName; Upstream = $upstream
    }
    if (-not (Confirm-YesNo (Get-LocaleMessage -Key 'gsync.confirm.pushToRemote') -Default "y")) {
        Write-Host (Get-LocaleMessage -Key 'gsync.msg.git.pushSkipped') -ForegroundColor (Resolve-SafeColor -ColorName 'Gray' -Fallback 'DarkGray')
        Stop-Log
        Stop-GSyncRun -Code 0
    }

    Write-Progress -Activity "Pushing to remote..." -Status "Pushing $localBranch → $remoteName"
    if ($DryRun) {
        Write-Progress -Activity "Pushing to remote..." -Completed
        Write-Log (Get-LocaleMessage -Key 'gsync.msg.dryRun.skipPush' -MessageArgs @("$remoteName/$localBranch")) -Level Info
    } elseif ($PSCmdlet.ShouldProcess("remote repository", "Push changes")) {
        if (Get-Command Send-BuildEvent -ErrorAction SilentlyContinue) {
            Send-BuildEvent -Name $script:EventConstants.PushStart -Data @{
                CorrelationId = $script:GSync.CorrelationId
                RemoteName    = $remoteName
                Branch        = $localBranch
            } -Source 'gsync'
        }
        $pushSuccess = Invoke-GitPush -RemoteName $remoteName -Branch $localBranch -Upstream $upstream -RemoteExists $remoteExists -Retry $cfg.git.retryCount
        if (-not $pushSuccess) {
            if (Get-Command Send-BuildEvent -ErrorAction SilentlyContinue) {
                Send-BuildEvent -Name $script:EventConstants.PushComplete -Data @{
                    CorrelationId = $script:GSync.CorrelationId
                    Success       = $false
                } -Source 'gsync'
            }
            Write-GSyncError (Get-LocaleMessage -Key 'gsync.err.pushFailedMultipleAttempts')
            Send-GSyncNotification -Config $cfg -Status "failure" -Message "Push failed"
            Invoke-GSyncFailureRecovery -Reason 'push failed'
            Stop-GSyncRun -Code 1
        }
        if (Get-Command Send-BuildEvent -ErrorAction SilentlyContinue) {
            Send-BuildEvent -Name $script:EventConstants.PushComplete -Data @{
                CorrelationId = $script:GSync.CorrelationId
                Success       = $true
            } -Source 'gsync'
        }
    }
    $null = Invoke-SyncPipelinePhase -Phase 'post-push' -Context @{
        Phase = 'post-push'; Project = (Get-Location).Path; Config = $cfg; ConfigPath = $ConfigPath; DryRun = [bool]$DryRun
        CorrelationId = $script:GSync.CorrelationId; TenantId = $script:GSync.TenantId
        LocalBranch = $localBranch; RemoteName = $remoteName; Upstream = $upstream
    }
    Write-Progress -Activity "Pushing to remote..." -Completed

    $script:GSync.EndTime = Get-Date
    $duration = $script:GSync.EndTime - $script:GSync.StartTime
    # Outcome metrics, Prometheus exposition and trace export are owned by
    # Add-GSyncOutcomeMetric / Stop-GSyncRun, so success and failure are
    # measured by the same code path (see the helper near the top of this file).
    # Supply-chain artifacts (SBOM + provenance + policy) used to run only in
    # the self-test, so a normal sync produced no evidence. Generate them at the
    # end of the sync when the feature is enabled. Artifacts land in the
    # project's configured report directory and do not modify tracked files.
    if ($cfg.supplyChain -and $cfg.supplyChain.enabled -and (Get-Command Invoke-SyncSupplyChainChecks -ErrorAction SilentlyContinue)) {
        try {
            $state = [PSCustomObject]@{ SyncConfig = $cfg }
            $sc = Invoke-SyncSupplyChainChecks -Root $projectDir -ToolName 'gsync' -State $state
            Write-Log (Get-LocaleMessage -Key 'gsync.msg.supplyChain.generated' -MessageArgs @($sc.SbomPath, $sc.ProvenancePath)) -Level Info
            if ($sc.Policy -and -not $sc.Passed) {
                Write-Log (Get-LocaleMessage -Key 'gsync.msg.supplyChain.policyFailed' -MessageArgs @(@($sc.Policy.Violations).Count)) -Level Warn
            }
        } catch {
            Write-Log (Get-LocaleMessage -Key 'gsync.msg.supplyChain.failed' -MessageArgs @($($_.Exception.Message))) -Level Warn
        }
    }
    # Retention: the snapshot directory was unbounded because Remove-SyncSnapshot
    # had no caller. Keep the newest 20 and drop anything older than 14 days.
    if (Get-Command Prune-SyncSnapshots -ErrorAction SilentlyContinue) {
        try { $null = Prune-SyncSnapshots -MaxSnapshots 20 -RetentionDays 14 -SnapshotsDir (Join-Path $moduleRoot '.sync_snapshots') } catch { }
    }
    # Deploy targets: run configured post-sync targets (best-effort, errors do not fail sync)
    if (Invoke-SyncDeployTargets -Config $cfg) {
        Write-SubLog (Get-LocaleMessage -Key 'gsync.msg.deploy.completed') -Level Info
    } else {
        Write-SubLog (Get-LocaleMessage -Key 'gsync.msg.deploy.warning') -Level Warn
    }
    $postSyncStepResults = @(Invoke-SyncSteps -Config $cfg -Phase 'post-sync' -Project (Get-Location).Path -ConfigPath $ConfigPath -DryRun:$DryRun)
    if ($cfg.steps -and $cfg.steps.failOnError -and @($postSyncStepResults | Where-Object { $_.Status -eq 'error' }).Count -gt 0) {
        Write-GSyncError (Get-LocaleMessage -Key 'gsync.msg.steps.failed' -MessageArgs @('post-sync', 'steps.failOnError=true'))
        Stop-GSyncRun -Code 1
    }
    $null = Write-GSyncReleaseInfo -Root (Split-Path -Parent $PSScriptRoot)
    Write-StepTitle (Get-LocaleMessage -Key 'gsync.step.completedSeconds' -MessageArgs @($duration.TotalSeconds.ToString('F1'))) (Resolve-SafeColor -ColorName 'Succ' -Fallback 'Green')
    Send-GSyncNotification -Config $cfg -Status "success" -Message "Sync completed"
    if (Get-Command Send-BuildEvent -ErrorAction SilentlyContinue) {
        Send-BuildEvent -Name $script:EventConstants.SyncComplete -Data @{
            CorrelationId = $script:GSync.CorrelationId
            DurationSec   = [math]::Round($duration.TotalSeconds, 2)
            Success       = $true
        } -Source 'gsync'
    }
    Stop-Log

    # Cleanup environment variables
    Remove-Item Env:GIT_SSH_COMMAND -ErrorAction SilentlyContinue
    Remove-Item Env:GIT_PAGER -ErrorAction SilentlyContinue
    Remove-Item Env:PAGER -ErrorAction SilentlyContinue
    Remove-Item Env:GIT_CONFIG_PARAMETERS -ErrorAction SilentlyContinue
    }

Export-ModuleMember -Function @('Start-GSync', 'Invoke-GSyncFailureRecovery', 'Invoke-EnabledSyncPlugins', 'Get-GSyncToolRoot')
