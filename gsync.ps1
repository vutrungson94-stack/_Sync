#Requires -Version 5.1
#!/usr/bin/env pwsh
# ==============================================================================
# gsync.ps1 — Git Sync VIP PRO  |  Entry Point
# Supports: MAUI · Blazor · ASP.NET · Angular · React · Vue · Python · Go · Java
# Runs on: Windows · Linux · macOS  |  PowerShell 5.1+ / pwsh 7+
# ==============================================================================
# USAGE:
#   ./gsync.ps1                       – Normal run (with prompts)
#   ./gsync.ps1 -Yes                  – Auto "yes" to all prompts (CI/CD)
#   ./gsync.ps1 -No                   – Auto "no" to all prompts (dry-run)
#   ./gsync.ps1 -NonInteractive       – Use defaults for each prompt, no questions
#   ./gsync.ps1 -DryRun               – Dry run, no changes made
#   ./gsync.ps1 -ConfigPath ./my.json – Specify custom config
#   ./gsync.ps1 -RepoUrl <url>        – Clone/init repo if not exists
# ==============================================================================

[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter(Position = 0, HelpMessage = 'Target project/repo root to sync')]
    [string]$Project = '',
    [Alias('h')][switch]$Help,
    [switch]$SelfTest,
    [switch]$NonInteractive,
    [switch]$Yes,
    [switch]$No,
    [switch]$DryRun,
    [switch]$MultiRepo,
    [switch]$CreateSnapshot,
    [string]$ConfigPath = 'gsync.config.json',
    [string]$ConfigOverlay = '',
    [string]$RepoUrl    = '',
    [string]$RemoteName = '',
    [string]$Locale     = 'en',
    [string]$CommitMessage = ''
)

Set-StrictMode -Version 1.0
if ($ConfigOverlay) { $env:GSYNC_CONFIG_OVERLAY = $ConfigOverlay }

# ── The locale resolver ──────────────────────────────────────────────────────────
# The early parameter validation below already speaks the operator's language,
# so the resolver is loaded before anything else. It is imported from the
# tool's own Modules folder, never from the current directory.
$localeModuleFile = Join-Path (Join-Path $PSScriptRoot 'Modules') 'Locale.psm1'
if (Test-Path -LiteralPath $localeModuleFile) {
    Import-Module $localeModuleFile -Force -Global -DisableNameChecking -ErrorAction SilentlyContinue
}

# ── Early parameter validation (before importing module) ───────────────────────────
if ($Yes -and $No) {
    Write-Host (Get-LocaleMessage -Key 'gsync.msg.cli.yesAndNo') -ForegroundColor Red
    exit 1
}

# ── Import module ─────────────────────────────────────────────────────────────────────
$moduleFile = Join-Path $PSScriptRoot 'gsync.module.psm1'
if (-not (Test-Path $moduleFile)) {
    Write-Host (Get-LocaleMessage -Key 'gsync.msg.cli.moduleNotFound' -MessageArgs @($moduleFile)) -ForegroundColor Red
    Write-Host (Get-LocaleMessage -Key 'gsync.msg.cli.moduleHint') -ForegroundColor Yellow
    exit 1
}

if ($Help) {
    Write-Host @"
gsync.ps1 - Git Sync platform
Usage:
  .\gsync.ps1 [-Project <path>] [-NonInteractive] [-Yes] [-No] [-DryRun] [-ConfigPath <json>] [-RepoUrl <url>] [-RemoteName <name>] [-Help/-h/help]

Options:
  -Project <path>      target repo/project root to sync (changes working directory)
  -NonInteractive       use defaults without prompts
  -Yes                 auto-approve prompts
  -No                   auto-decline prompts
  -DryRun               simulate, no changes
  -CreateSnapshot       take a working-tree snapshot before commit (opt-in);
                        snapshot is stored under .sync_snapshots and can be
                        restored manually with Restore-SyncSnapshot if a later
                        commit/push fails
  -ConfigPath <json>    custom config file
  -RepoUrl <url>       clone/init repo if missing
  -RemoteName <name>    override remote
  -Help|-h              show this help and exit
"@
    exit 0
}

# Self-heal: keep an in-memory copy of this script.
$script:GsyncSelfBytes = $null
try { $script:GsyncSelfBytes = [System.IO.File]::ReadAllBytes($PSCommandPath) } catch { }

# If a target project was supplied, run from that directory.
if ($Project) {
    if (-not (Test-Path -LiteralPath $Project -PathType Container)) {
        Write-Host (Get-LocaleMessage -Key 'gsync.msg.cli.projectNotFound' -MessageArgs @($Project)) -ForegroundColor Red
        exit 1
    }
    Set-Location -LiteralPath $Project
    Write-Host (Get-LocaleMessage -Key 'gsync.msg.cli.targetProject' -MessageArgs @($Project)) -ForegroundColor DarkGray
}

# Resolve -ConfigPath ONCE, to an absolute path, before anything can bootstrap a
# default file. A relative value used to resolve against whatever directory the
# process happened to have as CWD, and Config.Import-Config writes a default
# config when the path is missing - which is how a stray gsync.config.json
# appeared in a workspace that merely holds several repositories.
#   * omitted            -> the tool's own config  (<tool root>/gsync.config.json)
#   * relative           -> relative to the PROJECT being synced, not the launcher
#   * absolute           -> used as given
if ([string]::IsNullOrWhiteSpace($ConfigPath)) {
    $ConfigPath = Join-Path $PSScriptRoot 'gsync.config.json'
} elseif (-not [System.IO.Path]::IsPathRooted($ConfigPath)) {
    $ConfigPath = Join-Path (Get-Location).Path $ConfigPath
}

# Enterprise skeleton (opt-in). Loaded only when enterprise.enabled is true;
# see Enterprise/README.md and Docs/ADRs/ADR-0005-enterprise-skeleton.md.
# The .enterprise access below is what keeps the 'enterprise' config section
# from being flagged as dead by Tests/ConfigKeys.Tests.ps1.
$enterpriseCfg = $null
if (Test-Path -LiteralPath $ConfigPath -PathType Leaf) {
    try { $enterpriseCfg = (Get-Content -LiteralPath $ConfigPath -Raw | ConvertFrom-Json) } catch { }
}
if ($enterpriseCfg -and $enterpriseCfg.enterprise -and $enterpriseCfg.enterprise.enabled) {
    $entModule = Join-Path $PSScriptRoot 'Enterprise/Enterprise.psm1'
    if (Test-Path -LiteralPath $entModule -PathType Leaf) {
        Import-Module $entModule -Force -DisableNameChecking -ErrorAction SilentlyContinue
    }
}

# Refuse to run against a folder that merely holds several repository roots and
# has no project marker of its own. This is a generic workspace-root check: the
# previous version hardcoded the names of sibling tools, which coupled three
# independent systems and broke as soon as a tool folder was renamed or moved.
function Test-GSyncWorkspaceRoot {
    param([string]$Path)
    foreach ($m in @('package.json','pyproject.toml','Cargo.toml','go.mod','pom.xml','build.gradle','composer.json','Gemfile')) {
        if (Test-Path -LiteralPath (Join-Path $Path $m) -PathType Leaf) { return $false }
    }
    foreach ($m in @('*.sln','*.csproj','*.fsproj','*.vbproj','*.code-workspace')) {
        if (@(Get-ChildItem -LiteralPath $Path -Filter $m -File -ErrorAction SilentlyContinue).Count -gt 0) { return $false }
    }
    if (Test-Path -LiteralPath (Join-Path $Path '.git')) { return $false }
    $nested = @(Get-ChildItem -LiteralPath $Path -Directory -ErrorAction SilentlyContinue | Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName '.git') }).Count
    return ($nested -ge 2)
}
$targetDir = (Get-Location).Path
if (-not ($Help -or $SelfTest) -and (Test-GSyncWorkspaceRoot -Path $targetDir)) {
    # A workspace root holds independent repositories. A byte-level sync cannot
    # see their boundaries, so this is where multi-repo takes over: it drives
    # git per repository and reports one verdict per repo.
    $cfgForMulti = $ConfigPath
    if (-not (Test-Path -LiteralPath $cfgForMulti -PathType Leaf)) {
        $cfgForMulti = Join-Path $PSScriptRoot 'gsync.config.json'
    }
    $mrCfg = $null
    if (Test-Path -LiteralPath $cfgForMulti -PathType Leaf) {
        try { $mrCfg = (Get-Content -LiteralPath $cfgForMulti -Raw | ConvertFrom-Json).multiRepo } catch { }
    }
    if ($MultiRepo.IsPresent -or ($mrCfg -and $mrCfg.enabled -eq $true)) {
        $null = Import-Module (Join-Path $PSScriptRoot 'Modules/MultiRepo.psm1') -Force -Global -DisableNameChecking -ErrorAction SilentlyContinue
        if (-not (Get-Command Start-MultiRepoSync -ErrorAction SilentlyContinue)) {
            Write-Host (Get-LocaleMessage -Key 'gsync.msg.multiRepo.loadFailed') -ForegroundColor Red
            exit 1
        }
        $mr = @(Start-MultiRepoSync -RootRepoPath $targetDir -ConfigPath $cfgForMulti)
        $bad = @($mr | Where-Object { $_.Status -eq 'error' })
        if ($bad.Count -gt 0) {
            Write-Host (Get-LocaleMessage -Key 'gsync.msg.multiRepo.failed' -MessageArgs @($bad.Count, $mr.Count)) -ForegroundColor Red
            exit 1
        }
        Write-Host (Get-LocaleMessage -Key 'gsync.msg.multiRepo.done' -MessageArgs @($mr.Count)) -ForegroundColor Green
        exit 0
    }
    Write-Host (Get-LocaleMessage -Key 'gsync.msg.cli.workspaceRoot') -ForegroundColor Red
    exit 1
}

# Ensure the project .gitignore covers gsync runtime artifacts. Patterns come
# from config (project.gitignorePatterns), never hardcoded here.
try {
    $cfgPath = $ConfigPath
    if (-not (Test-Path -LiteralPath $cfgPath -PathType Leaf)) {
        $cfgPath = Join-Path $PSScriptRoot 'gsync.config.json'
    }
    if (Test-Path -LiteralPath $cfgPath -PathType Leaf) {
        $cfg = Get-Content -LiteralPath $cfgPath -Raw | ConvertFrom-Json
        $patterns = @()
          if ($cfg -and $cfg.project -and $cfg.project.gitignorePatterns) { $patterns = @($cfg.project.gitignorePatterns) }
          # Never write the patterns into this tool's own repository, and never
          # into a workspace root that merely holds several nested repositories.
          $isToolRoot = ([System.IO.Path]::GetFullPath($targetDir).TrimEnd('/', '\') -eq [System.IO.Path]::GetFullPath($PSScriptRoot).TrimEnd('/', '\'))
          $isWorkspaceRoot = Test-GSyncWorkspaceRoot -Path $targetDir
          if ($patterns.Count -gt 0 -and -not $isToolRoot -and -not $isWorkspaceRoot) {
              $gi = Join-Path $targetDir '.gitignore'
              $existingText = ''
              if (Test-Path -LiteralPath $gi -PathType Leaf) { $existingText = [System.IO.File]::ReadAllText($gi) }
              $existing = @($existingText -split "`r?`n")
              $set = @{}
              foreach ($e in $existing) { $t = $e.Trim(); if ($t) { $set[$t] = $true } }
              $toAdd = @()
              foreach ($p in $patterns) { $pt = [string]$p; if (-not $set.ContainsKey($pt)) { $toAdd += $pt } }
              if ($toAdd.Count -gt 0) {
                  $newline = if ($existingText -match "`r`n") { "`r`n" } else { "`n" }
                  $block = @('', '# Auto-added by gsync (project gitignore patterns)') + $toAdd
                  $addition = ($block -join $newline) + $newline
                  $utf8 = New-Object System.Text.UTF8Encoding($false)
                  # AppendOnly: the existing content is never rewritten.
                  $stream = [System.IO.File]::Open($gi, [System.IO.FileMode]::Append, [System.IO.FileAccess]::Write, [System.IO.FileShare]::Read)
                  try { $bytes = $utf8.GetBytes($addition); $stream.Write($bytes, 0, $bytes.Length) } finally { $stream.Dispose() }
              }
          }
    }
} catch { }

try {
    Import-Module $moduleFile -Force -ErrorAction Stop
} catch {
    Write-Host (Get-LocaleMessage -Key 'gsync.msg.cli.cannotLoadModule' -MessageArgs @($($_.Exception.Message))) -ForegroundColor Red
    exit 1
}

if ($SelfTest.IsPresent) {
    # The SelfTest path returns before Start-GSync selects a locale, so the
    # catalogs were never loaded and every gate message degraded to its key.
    try {
        Import-LocaleResource -Locale 'en' | Out-Null
        Set-CurrentLocale -Locale 'en'
    } catch { }
    $fail = 0
    # Shipped sources only - the SAME exclusion the CI parse gate uses
    # (gsync.yml: 'Parse every shipped script'). A snapshot or build tree is
    # data, not code; scanning it made the local gate red for files CI never
    # looks at, which is a contradiction between two gates, not a defect.
    $parseExclude = '\\.git\\|\\.gbuild\\|\\.sync_snapshots|build-reports\\|logs\\|TestResults\\|\\.tools\\|\\obj\\|\\bin\\'
    $files = @(Get-ChildItem -LiteralPath $PSScriptRoot -Recurse -File -Force |
        Where-Object { $_.Extension -in @('.ps1', '.psm1', '.psd1') } |
        Where-Object { $_.FullName -notmatch $parseExclude })
    foreach ($f in $files) {
        $tk = $null; $er = $null
        try { $null = [System.Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$tk, [ref]$er) } catch { $fail++; Write-Host (Get-LocaleMessage -Key 'gsync.msg.selftest.parseError' -MessageArgs @($f.FullName)); continue }
        if ($er -and $er.Count -gt 0) {
            $fail++
            # The locale catalog is not loaded in the SelfTest path, so
            # Get-LocaleMessage echoes the key. Name the file anyway: a parse
            # failure without a file name is not actionable.
            Write-Host (Get-LocaleMessage -Key 'gsync.msg.selftest.parseError' -MessageArgs @($f.FullName))
            Write-Host ("  {0}:{1} {2}" -f $f.FullName, $er[0].Extent.StartLineNumber, $er[0].Message)
        }
    }
    if ($fail -gt 0) { Write-Host (Get-LocaleMessage -Key 'gsync.msg.selftest.parseFailed' -MessageArgs @($fail)); exit 1 }
    Write-Host (Get-LocaleMessage -Key 'gsync.msg.selftest.parseOk' -MessageArgs @($($files.Count)))
    $cfgPath = Join-Path $PSScriptRoot 'gsync.config.json'
    if (Test-Path -LiteralPath $cfgPath) {
        try { $null = Get-Content -LiteralPath $cfgPath -Raw | ConvertFrom-Json; Write-Host (Get-LocaleMessage -Key 'gsync.msg.selftest.configOk') }
        catch { Write-Host (Get-LocaleMessage -Key 'gsync.msg.selftest.configFailed'); exit 1 }
    }
    $modFile = Join-Path $PSScriptRoot 'gsync.module.psm1'
    try { Import-Module $modFile -Force -ErrorAction Stop; Write-Host (Get-LocaleMessage -Key 'gsync.msg.selftest.moduleOk') }
    catch { Write-Host (Get-LocaleMessage -Key 'gsync.msg.selftest.moduleFailed' -MessageArgs @($($_.Exception.Message))); exit 1 }
      $depFile = Join-Path (Join-Path $PSScriptRoot 'Modules') 'ModuleDependencies.psm1'
    if (Test-Path $depFile) {
        try {
            Import-Module $depFile -ErrorAction Stop
            $verdict = Test-ModuleDependencies -ModulesRoot (Join-Path $PSScriptRoot 'Modules')
            if ($verdict.Passed) { Write-Host (Get-LocaleMessage -Key 'gsync.msg.selftest.depsOk' -MessageArgs @($($verdict.ModuleCount))) }
            else { Write-Host (Get-LocaleMessage -Key 'gsync.msg.selftest.depsFailed' -MessageArgs @($($verdict.Summary))); exit 1 }
        } catch { Write-Host (Get-LocaleMessage -Key 'gsync.msg.selftest.depsFailedEx' -MessageArgs @($($_.Exception.Message))); exit 1 }
    }
    # Process metrics (CMMI L5) gate
    $pmFile = Join-Path (Join-Path $PSScriptRoot 'Modules') 'ProcessMetrics.psm1'
    if (Test-Path -LiteralPath $pmFile -PathType Leaf) {
        try {
            if (Get-Module -Name 'ProcessMetrics' -ErrorAction SilentlyContinue) { Import-Module $pmFile -Global -DisableNameChecking -ErrorAction Stop } else { Import-Module $pmFile -Force -Global -DisableNameChecking -ErrorAction Stop }
            $pm = Get-SyncProcessMetrics -ToolRoot $PSScriptRoot
            if (-not $pm -or @($pm.Classes).Count -lt 3) { throw (Get-LocaleMessage -Key 'gsync.msg.selftest.adoptionClasses' -MessageArgs @(3, @($pm.Classes).Count)) }
            if ($pm.UnmeasuredCount -gt 0) { throw (Get-LocaleMessage -Key 'gsync.msg.selftest.metricsClassFailed' -MessageArgs @(($pm.UnmeasuredClasses -join ', '))) }
            $cmp = Compare-SyncProcessTrend -Metrics $pm -ToolRoot $PSScriptRoot
            if (-not $cmp.HasFloor) { throw (Get-LocaleMessage -Key 'gsync.msg.selftest.noAdoptionFloor') }
            if (@($cmp.Regressions).Count -gt 0) {
                foreach ($r in @($cmp.Regressions)) {
                    Write-Host (Get-LocaleMessage -Key 'gsync.msg.selftest.metricsClassFailed' -MessageArgs @($($r.Class))) -ForegroundColor Red
                    $cls = @($pm.Classes) | Where-Object { $_.Class -eq $r.Class } | Select-Object -First 1
                    if ($cls -and $cls.Offenders) {
                        foreach ($o in @($cls.Offenders)) { Write-Host ("    {0}" -f $o) }
                    }
                }
                exit 1
            }
            Write-Host (Get-LocaleMessage -Key 'gsync.msg.selftest.metricsOk' -MessageArgs @($($pm.ClassesAtParity), $($pm.ClassCount), $($pm.MeanAdoption), $($pm.TotalRemaining)))
            # L5: the trend file is the curve; append ONE record per run. The floor
            # comparison above covers fresh checkouts; the trend is the SPC series.
            # Best-effort only: history must not make the self-test red.
            try {
                $trendPath = Write-SyncProcessTrend -Metrics $pm -ToolRoot $PSScriptRoot -Channel $(if ($env:GITHUB_ACTIONS) { 'ci' } else { 'local' })
                Write-Host ("process-trend: sample appended to {0}" -f $trendPath)
            } catch {
                Write-Host ("process-trend: history append failed (non-fatal): {0}" -f $_.Exception.Message)
            }
        } catch {
            Write-Host (Get-LocaleMessage -Key 'gsync.msg.selftest.metricsFailedEx' -MessageArgs @($($_.Exception.Message))) -ForegroundColor Red
            Write-Host ("  {0}" -f $_.Exception.Message)
            Write-Host ("  {0}" -f $_.InvocationInfo.PositionMessage)
            if ($pm) { Write-Host ("  unmeasured: {0}" -f (@($pm.UnmeasuredClasses) -join ', ')) }
            exit 1
        }
    }
    # Process control / SLO gate. Honest by construction: with no incident
    # feed it reports insufficient-data; it only becomes a gate once real
    # records exist AND the operator sets slo.enforce = true.
    $pcFile = Join-Path (Join-Path $PSScriptRoot 'Modules') 'ProcessControl.psm1'
    if (Test-Path -LiteralPath $pcFile -PathType Leaf) {
        try {
            if (-not (Get-Module -Name 'ProcessControl' -ErrorAction SilentlyContinue)) {
                Import-Module $pcFile -Force -Global -DisableNameChecking -ErrorAction Stop
            }
            $pcfgPath = Join-Path $PSScriptRoot 'gsync.config.json'
            $pcfg = Get-Content -LiteralPath $pcfgPath -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($pcfg -and $pcfg.slo -and $pcfg.slo.enabled) {
                $incidentPath = [string]$pcfg.slo.incidentLedgerPath
                if (-not [System.IO.Path]::IsPathRooted($incidentPath)) { $incidentPath = Join-Path $PSScriptRoot $incidentPath }
                $sloResult = Test-GSyncIncidentSlo -LedgerPath $incidentPath -Config $pcfg
                $controlResult = Test-GSyncChangeFailureControl -HistoryPath (Join-Path $PSScriptRoot 'Tests/ci-run-history.json') -Config $pcfg
                $sloFindings = if (@($sloResult.Findings).Count -gt 0) { @($sloResult.Findings) -join '; ' } else { '-' }
                $ctlFindings = if (@($controlResult.Findings).Count -gt 0) { @($controlResult.Findings) -join '; ' } else { '-' }
                Write-Host (Get-LocaleMessage -Key 'gsync.msg.slo.result' -MessageArgs @($sloResult.Status, $sloFindings, $controlResult.Status, $ctlFindings))
                if ($pcfg.slo.enforce -and ($sloResult.Status -eq 'violation' -or $controlResult.Status -eq 'violation')) { exit 1 }
            }
        } catch {
            Write-Host (Get-LocaleMessage -Key 'gsync.msg.selftest.metricsFailedEx' -MessageArgs @($_.Exception.Message)) -ForegroundColor Red
            exit 1
        }
    }
    # Cross-project evidence (report-only). Enabled by an operator who lists
    # sibling repositories; nothing is written into those repositories.
    $xpFile = Join-Path (Join-Path $PSScriptRoot 'Modules') 'CrossProject.psm1'
    if (Test-Path -LiteralPath $xpFile -PathType Leaf) {
        try {
            $xcfg = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'gsync.config.json') -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($xcfg -and $xcfg.crossProject -and $xcfg.crossProject.enabled -and @($xcfg.crossProject.projects).Count -gt 0) {
                if (-not (Get-Module -Name 'CrossProject' -ErrorAction SilentlyContinue)) {
                    Import-Module $xpFile -Force -Global -DisableNameChecking -ErrorAction Stop
                }
                $xpath = [string]$xcfg.crossProject.reportPath
                if (-not [System.IO.Path]::IsPathRooted($xpath)) { $xpath = Join-Path $PSScriptRoot $xpath }
                $xreport = Export-GSyncCrossProjectReport -Projects @($xcfg.crossProject.projects) -OutputPath $xpath -ToolRoot $PSScriptRoot
                Write-Host (Get-LocaleMessage -Key 'gsync.msg.crossproject.result' -MessageArgs @($xreport.summary.total, $xreport.summary.adopted))
            }
        } catch {
            Write-Host (Get-LocaleMessage -Key 'gsync.msg.selftest.metricsFailedEx' -MessageArgs @($_.Exception.Message)) -ForegroundColor Red
            exit 1
        }
    }
    # Security gate (secret scan + sensitive files + dependency audit).
    $secFile = Join-Path (Join-Path $PSScriptRoot 'Modules') 'Security.psm1'
    if (Test-Path -LiteralPath $secFile -PathType Leaf) {
        try {
            if (Get-Module -Name 'Security' -ErrorAction SilentlyContinue) { Import-Module $secFile -Global -DisableNameChecking -ErrorAction Stop } else { Import-Module $secFile -Force -Global -DisableNameChecking -ErrorAction Stop }
            $sec = Invoke-SyncSecurityScan -Root $PSScriptRoot
            if (-not $sec.Passed) {
                foreach ($f in @($sec.Findings)) { Write-Host (Get-LocaleMessage -Key 'gsync.msg.selftest.securityFailed' -MessageArgs @($($f.Check), $($f.File), $($f.Line), $($f.Detail))) -ForegroundColor Red }
                exit 1
            }
            $sec.Checks | ForEach-Object { Write-Host (Get-LocaleMessage -Key 'gsync.msg.selftest.securityCheckOk' -MessageArgs @($($_.Check))) }
        } catch { Write-Host (Get-LocaleMessage -Key 'gsync.msg.selftest.securityFailedEx' -MessageArgs @($($_.Exception.Message))) -ForegroundColor Red; exit 1 }
    }
    # Plugin registry gate (discovery + contract validation).
    $prFile = Join-Path (Join-Path $PSScriptRoot 'Modules') 'PluginRegistry.psm1'
    if (Test-Path -LiteralPath $prFile -PathType Leaf) {
        try {
            if (Get-Module -Name 'PluginRegistry' -ErrorAction SilentlyContinue) { Import-Module $prFile -Global -DisableNameChecking -ErrorAction Stop } else { Import-Module $prFile -Force -Global -DisableNameChecking -ErrorAction Stop }
            # plugins.enabledPlugins / plugins.disabledPlugins come from the config
            # so the registry has one owner for what is allowed to load.
            $enabledPlugins = @(); $disabledPlugins = @(); $pluginsEnabled = $true
            $cfgFile = Join-Path $PSScriptRoot 'gsync.config.json'
            if (Test-Path -LiteralPath $cfgFile -PathType Leaf) {
                try {
                    $pcfg = Get-Content -LiteralPath $cfgFile -Raw | ConvertFrom-Json
                    if ($pcfg -and $pcfg.plugins) {
                        if ($null -ne $pcfg.plugins.enabledPlugins) { $enabledPlugins = @($pcfg.plugins.enabledPlugins) }
                        if ($null -ne $pcfg.plugins.disabledPlugins) { $disabledPlugins = @($pcfg.plugins.disabledPlugins) }
                        if ($pcfg.plugins.PSObject.Properties.Name -contains 'enabled') { $pluginsEnabled = [bool]$pcfg.plugins.enabled }
                    }
                } catch { }
            }
            if (-not $pluginsEnabled) {
                Write-Host (Get-LocaleMessage -Key 'gsync.msg.plugin.disabled') -ForegroundColor Yellow
            }
            else {
            $pgate = Invoke-SyncPluginGate -Root (Join-Path $PSScriptRoot 'Plugins') -Enabled $enabledPlugins -Disabled $disabledPlugins
            if (-not $pgate.Passed) {
                foreach ($f in @($pgate.Findings)) { Write-Host (Get-LocaleMessage -Key 'gsync.msg.selftest.pluginFailed' -MessageArgs @($($f.Plugin), $($f.Detail))) -ForegroundColor Red }
                exit 1
            }
            Write-Host (Get-LocaleMessage -Key 'gsync.msg.selftest.pluginsOk' -MessageArgs @(@($pgate.Registered).Count, (@($pgate.Plugins) | Where-Object { $_.Contract -eq 'Prefixed' }).Count, (@($pgate.Plugins) | Where-Object { $_.Contract -eq 'Flat' }).Count))
            }
        } catch { Write-Host (Get-LocaleMessage -Key 'gsync.msg.selftest.pluginsFailedEx' -MessageArgs @($($_.Exception.Message))) -ForegroundColor Red; exit 1 }
    }
    # Metrics / OTLP contract (exposition + export payload shape).
    $mxFile = Join-Path (Join-Path $PSScriptRoot 'Modules') 'Metrics.psm1'
    if (Test-Path -LiteralPath $mxFile -PathType Leaf) {
        try {
            if (Get-Module -Name 'Metrics' -ErrorAction SilentlyContinue) { Import-Module $mxFile -Global -DisableNameChecking -ErrorAction Stop } else { Import-Module $mxFile -Force -Global -DisableNameChecking -ErrorAction Stop }
            New-SyncMetricCounter -Name 'gsync_selftest_total' -Help 'self-test counter'
            Add-SyncMetric -Name 'gsync_selftest_total' -Value 1
            # The metric NAME is the contract, not the human message. The
            # previous check passed the localized text of
            # 'gsync.msg.selftest.counterNotIncremented' to
            # Get-MetricCounterValue, so it looked up a counter called
            # "counter did not increment", found nothing, and failed the gate
            # on a metric that HAD been incremented. The gate was checking the
            # wrong thing and could never pass.
            if ((Get-MetricCounterValue -Name 'gsync_selftest_total') -lt 1) { throw (Get-LocaleMessage -Key 'gsync.msg.selftest.counterNotIncremented') }
            $prom = Get-MetricsAsPrometheus
            # The exposition must CONTAIN the counter, not the error message.
            if ($prom -notmatch 'gsync_selftest_total') { throw (Get-LocaleMessage -Key 'gsync.msg.selftest.prometheusMissing') }
            $otlp = New-SyncOtlpMetricsBody -ServiceName 'gsync'
            $otlpJson = $otlp | ConvertTo-Json -Depth 12 -Compress
            # The payload must CONTAIN the OTLP shape and the counter. The
            # previous check asserted the body did NOT contain the error
            # message - i.e. it threw precisely when the body was VALID, so
            # the gate could never pass.
            if ($otlpJson -notmatch 'scopeMetrics' -or $otlpJson -notmatch 'gsync_selftest_total') { throw (Get-LocaleMessage -Key 'gsync.msg.selftest.otlpInvalid') }
            Write-Host (Get-LocaleMessage -Key 'gsync.msg.selftest.metricsOkShort')
        } catch { Write-Host (Get-LocaleMessage -Key 'gsync.msg.selftest.metricsFailedShort' -MessageArgs @($($_.Exception.Message))) -ForegroundColor Red; exit 1 }
    }
    # Supply chain (SBOM + provenance + policy gate).
    $scFile = Join-Path (Join-Path $PSScriptRoot 'Modules') 'SupplyChain.psm1'
    if (Test-Path -LiteralPath $scFile -PathType Leaf) {
        try {
            if (Get-Module -Name 'SupplyChain' -ErrorAction SilentlyContinue) { Import-Module $scFile -Global -DisableNameChecking -ErrorAction Stop } else { Import-Module $scFile -Force -Global -DisableNameChecking -ErrorAction Stop }
            $sbom = New-SyncSbom -Root $PSScriptRoot -ToolName 'gsync'
            # The FORMAT is a machine contract: 'CycloneDX' / '1.5'. Comparing
            # it with the localized MESSAGE text could never succeed, so the
            # gate failed on a document that was in fact a valid CycloneDX
            # SBOM.
            if ($sbom.bomFormat -ne 'CycloneDX' -or $sbom.specVersion -ne '1.5') { throw (Get-LocaleMessage -Key 'gsync.msg.selftest.sbomNotCycloneDx') }
            $sbomJson = $sbom | ConvertTo-Json -Depth 12 -Compress
            if ($sbomJson -notmatch '"components"') { throw (Get-LocaleMessage -Key 'gsync.msg.selftest.sbomNoComponents') }
            $pgate = Invoke-SyncSbomPolicyGate -Sbom $sbom -Root $PSScriptRoot
            if (-not $pgate.Passed) {
                foreach ($v in @($pgate.Violations)) { Write-Host (Get-LocaleMessage -Key 'gsync.msg.selftest.sbomDenied' -MessageArgs @($($v.Component), $($v.Version), $($v.Rule))) -ForegroundColor Red }
                exit 1
            }
            $prov = New-SyncProvenance -Root $PSScriptRoot -ToolName 'gsync'
            if (-not $prov.predicateType) { throw (Get-LocaleMessage -Key 'gsync.msg.selftest.provenanceMissing') }
            Write-Host (Get-LocaleMessage -Key 'gsync.msg.selftest.sbomOk' -MessageArgs @($($sbom.specVersion), @($sbom.components).Count, $($pgate.Enforcement)))
        } catch { Write-Host (Get-LocaleMessage -Key 'gsync.msg.selftest.sbomFailedEx' -MessageArgs @($($_.Exception.Message))) -ForegroundColor Red; exit 1 }
    }
    Write-Host (Get-LocaleMessage -Key 'gsync.msg.selftest.passed')
    exit 0
}

# ── Call main function ────────────────────────────────────────────────────────────────
$params = @{
    NonInteractive = $NonInteractive
    Yes            = $Yes
    No             = $No
    DryRun         = $DryRun
    CreateSnapshot = $CreateSnapshot
    ConfigPath     = $ConfigPath
    WhatIf         = $WhatIfPreference
}
if ($RepoUrl)    { $params['RepoUrl']    = $RepoUrl }
if ($RemoteName) { $params['RemoteName'] = $RemoteName }
if ($Locale)     { $params['Locale']     = $Locale }
if ($CommitMessage) { $params['CommitMessage'] = $CommitMessage }

Start-GSync @params | Out-Null

# enterprise skeleton: see Enterprise/README.md
