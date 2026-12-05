#Requires -Version 5.1
Set-StrictMode -Version 1.0

# MultiRepo.psm1 - parallel multi-repository sync for _Sync.
#
# WHY THIS MODULE EXISTS
# A workspace root holds several independent git repositories. gsync.ps1
# refuses to run there (Test-GSyncWorkspaceRoot) because a byte-level sync
# cannot see repository boundaries. This module is the honest answer: it does
# NOT reimplement the pipeline, it drives `git` per repository and reports a
# per-repo verdict, so one broken repo never hides the others.
#
# Semantics (deliberately small and explicit):
#   discovery : config `multiRepo.repos` wins (absolute, or relative to the
#               config file); otherwise one level of sub-directories that
#               contain `.git` (directory OR file - worktrees and submodules
#               carry `.git` as a file);
#   mode      : `git` (default) runs fetch/pull per repo; `pipeline` runs the
#               real gsync.ps1 per repo so plugins, hooks and deploy targets
#               apply to every repository;
#   per repo  : dirty tree -> skipped (never stashed implicitly);
#               no remote -> skipped; no upstream -> skipped;
#               fetch (with retry) then `pull --ff-only` (default),
#               `pull --rebase`, or nothing (`pullMode = fetch`);
#   safety    : one run at a time per workspace (lock file, stale locks are
#               reclaimed), and a hung repo is stopped after `timeoutSec`.
#
# The worker scriptblock is self-contained on purpose: a Start-Job runspace
# does not inherit module functions, so it may only use `git`, child
# processes and built-in cmdlets. That keeps the sequential and the parallel
# path byte-identical.

function Write-MultiRepoLog {
    param(
        [string]$Message,
        [ValidateSet('Info', 'Warn', 'Error')][string]$Level = 'Info'
    )
    if (Get-Command Write-Log -ErrorAction SilentlyContinue) {
        Write-Log $Message -Level $Level
    }
    else {
        Write-Host $Message
    }
}

function Find-GSyncRepo {
    param(
        [Parameter(Mandatory)][string]$Path,
        [ValidateRange(0, 4)][int]$Depth = 1
    )
    $found = @()
    if (Test-Path -LiteralPath (Join-Path $Path '.git')) {
        $found += (Resolve-Path -LiteralPath $Path).Path
    }
    if ($Depth -le 0) { return $found }
    foreach ($d in @(Get-ChildItem -LiteralPath $Path -Directory -Force -ErrorAction SilentlyContinue)) {
        if ($d.Name.StartsWith('.')) { continue }
        $found += @(Find-GSyncRepo -Path $d.FullName -Depth ($Depth - 1))
    }
    return $found
}

function Get-SyncRepoList {
    [CmdletBinding()]
    [OutputType([object[]])]
    param(
        [Parameter(Mandatory)][string]$RootRepoPath,
        [string]$ConfigPath = 'gsync.config.json',
        [ValidateRange(0, 4)][int]$Depth = 1
    )

    $list = @()
    if ($ConfigPath -and (Test-Path -LiteralPath $ConfigPath -PathType Leaf)) {
        $configDir = Split-Path -Parent (Resolve-Path -LiteralPath $ConfigPath).Path
        try {
            $json = Get-Content -LiteralPath $ConfigPath -Raw | ConvertFrom-Json
            if ($json.multiRepo -and $json.multiRepo.repos) {
                foreach ($r in @($json.multiRepo.repos)) {
                    if (-not $r) { continue }
                    $p = [string]$r
                    if (-not [System.IO.Path]::IsPathRooted($p)) { $p = Join-Path $configDir $p }
                    # Resolve-Path handles both literal paths and wildcards, so
                    # "repos": ["../*"] expands to every sibling repository.
                    $resolved = @()
                    try { $resolved = @(Resolve-Path -Path $p -ErrorAction Stop) } catch { $resolved = @() }
                    foreach ($hit in $resolved) {
                        if ($hit -and (Test-Path -LiteralPath $hit.Path)) { $list += $hit.Path }
                    }
                }
            }
        }
        catch { }
    }

    if ($list.Count -eq 0) {
        if (-not (Test-Path -LiteralPath $RootRepoPath -PathType Container)) { return @() }
        $list = @(Find-GSyncRepo -Path $RootRepoPath -Depth $Depth)
    }

    # Never sync this tool itself; never return duplicates.
    $self = $null
    if (Get-Command Get-GSyncToolRoot -ErrorAction SilentlyContinue) { $self = Get-GSyncToolRoot }
    $sep1 = [System.IO.Path]::DirectorySeparatorChar
    $sep2 = [System.IO.Path]::AltDirectorySeparatorChar
    $selfFull = ''
    if ($self) { $selfFull = [System.IO.Path]::GetFullPath([string]$self).TrimEnd($sep1, $sep2) }

    $seen = @{}
    $out = @()
    foreach ($p in $list) {
        $full = [System.IO.Path]::GetFullPath($p).TrimEnd($sep1, $sep2)
        if ($selfFull -and $full -eq $selfFull) { continue }
        $key = $full.ToLowerInvariant()
        if ($seen.ContainsKey($key)) { continue }
        $seen[$key] = $true
        $out += $full
    }

    $result = @($out)
    if ($result.Count -eq 0) { return @() }
    # Return the array itself: `return ,$result` around an array produces a
    # nested array, and the caller then iterates one element that is an array.
    return $result
}

# Self-contained worker: valid in module scope and inside a job runspace.
$script:SyncOneRepo = {
    param(
        [string]$RepoPath,
        [string]$PullMode,
        [bool]$SkipDirty,
        [string]$Mode = 'git',
        [string]$GsyncScript = '',
        [int]$MaxFetchAttempts = 2,
        [bool]$DoPush = $false,
        [bool]$DryRun = $false,
        [string]$StatePath = '',
        [bool]$Resume = $false,
        [string]$RepoStepsJson = '',
        [string]$RepoPluginsJson = ''
    )
    Set-StrictMode -Version 1.0

    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $status = 'ok'
    $message = ''
    $code = 0
    $localSha = ''
    $remoteSha = ''

    try {
        if (-not (Test-Path -LiteralPath (Join-Path $RepoPath '.git'))) {
            $status = 'error'
            $code = 1
            $message = 'no .git (file or directory)'
        }
        elseif ($Mode -eq 'pipeline') {
            # Delegate to the real per-project pipeline instead of re-implementing
            # git here: plugins, hooks, deploy targets and that project's own
            # gsync.config.json then apply to every repository.
            $gsyncOk = ($GsyncScript -and (Test-Path -LiteralPath $GsyncScript -PathType Leaf))
            if (-not $gsyncOk) {
                $status = 'error'
                $code = 1
                $message = 'pipeline mode: gsync.ps1 not found'
            }
            else {
                # Resolve the real PowerShell host. (Get-Process -Id $PID).Path is
                # the dotnet host when pwsh runs as `dotnet pwsh.dll`, and
                # `dotnet -File ...` fails. Prefer the pwsh binary next to $PSHOME,
                # which is correct inside a runspace pool (in-process) and a
                # Start-Job child alike.
                $exe = $null
                foreach ($cand in @((Join-Path $PSHOME 'pwsh.exe'), (Join-Path $PSHOME 'pwsh'))) {
                    if (Test-Path -LiteralPath $cand) { $exe = $cand; break }
                }
                if (-not $exe) { $exe = (Get-Process -Id $PID -ErrorAction SilentlyContinue).Path }
                if (-not $exe) { $exe = 'pwsh' }
                $overlayPath = ''
                $prevOverlay = $env:GSYNC_CONFIG_OVERLAY
                if ($RepoStepsJson -or $RepoPluginsJson) {
                    $overlay = @{}
                    if ($RepoStepsJson) { $overlay['steps'] = $RepoStepsJson | ConvertFrom-Json }
                    if ($RepoPluginsJson) { $overlay['plugins'] = $RepoPluginsJson | ConvertFrom-Json }
                    $overlayPath = Join-Path ([System.IO.Path]::GetTempPath()) ("gsync-repo-overlay-" + [guid]::NewGuid().ToString('N') + ".json")
                    $overlay | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $overlayPath -Encoding UTF8
                    $env:GSYNC_CONFIG_OVERLAY = $overlayPath
                }
                try {
                    $null = & $exe -NoProfile -NonInteractive -File $GsyncScript -Project $RepoPath -Yes 2>&1
                    $code = $LASTEXITCODE
                }
                finally {
                    if ($overlayPath) {
                        $env:GSYNC_CONFIG_OVERLAY = $prevOverlay
                        Remove-Item -LiteralPath $overlayPath -Force -ErrorAction SilentlyContinue
                    }
                }
                if ($code -ne 0) {
                    $status = 'error'
                    $message = "gsync.ps1 exited $code"
                }
                else {
                    $message = 'pipeline ok'
                }
            }
        }
        else {
            $st = & git -C $RepoPath status --porcelain 2>$null
            $dirty = ($LASTEXITCODE -eq 0 -and -not [string]::IsNullOrWhiteSpace(($st -join '')))

            if ($dirty -and $SkipDirty) {
                $status = 'skipped'
                $message = 'working tree dirty'
            }
            else {
                # A local-only repository has nothing to sync; reporting it as an
                # error made every batch that contained one go red.
                $remotes = & git -C $RepoPath remote 2>$null
                $hasRemote = ($LASTEXITCODE -eq 0 -and -not [string]::IsNullOrWhiteSpace(($remotes -join '')))

                if (-not $hasRemote) {
                    $status = 'skipped'
                    $message = 'no remote configured'
                }
                else {
                    # Retry: a transient network failure used to fail the whole repo.
                    $fetched = $false
                    for ($attempt = 1; $attempt -le $MaxFetchAttempts; $attempt++) {
                        $null = & git -C $RepoPath fetch --prune 2>&1
                        if ($LASTEXITCODE -eq 0) {
                            $fetched = $true
                            break
                        }
                        if ($attempt -lt $MaxFetchAttempts) {
                            Start-Sleep -Milliseconds (250 * $attempt)
                        }
                    }

                    if (-not $fetched) {
                        $status = 'error'
                        $code = $LASTEXITCODE
                        $message = "fetch failed after $MaxFetchAttempts attempt(s)"
                    }
                    else {
                        $out = @()
                        $localSha = ''
                        $upstreamName = ''
                        $remoteSha = ''
                        try {
                            $localSha = [string](& git -C $RepoPath rev-parse HEAD 2>$null | Select-Object -First 1)
                            $upstream = @(& git -C $RepoPath rev-parse --abbrev-ref --symbolic-full-name '@{u}' 2>$null)
                            if ($upstream.Count -gt 0) { $upstreamName = ([string]$upstream[0]).Trim() }
                            if ($upstreamName) {
                                $remoteSha = [string](& git -C $RepoPath rev-parse $upstreamName 2>$null | Select-Object -First 1)
                            }
                        } catch { }

                        # Resume: after a successful fetch, a repo already at the
                        # exact local+remote commit recorded by the previous run
                        # needs no pull. This is safe because it runs AFTER fetch;
                        # a repo whose remote moved is not skipped.
                        if ($Resume -and $StatePath -and $localSha -and $remoteSha) {
                            try {
                                $key = ([string]$RepoPath).TrimEnd([char]92, [char]47).ToLowerInvariant()
                                # Sharded per-repo state first: a worker reads only
                                # its own small file, so resume cost is O(1) in the
                                # number of repositories. Fall back to the aggregate
                                # file for backward compatibility.
                                $entryValue = $null
                                $shardDir = Join-Path (Split-Path $StatePath -Parent) '.gsync-multirepo.state.d'
                                $shardFile = ''
                                if (Test-Path -LiteralPath $shardDir -PathType Container) {
                                    $sha = [System.Security.Cryptography.SHA256]::Create()
                                    try {
                                        $hash = $sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($key))
                                        $shardName = ([System.BitConverter]::ToString($hash) -replace '-', '').Substring(0, 16).ToLowerInvariant() + '.json'
                                        $shardFile = Join-Path $shardDir $shardName
                                    } finally { $sha.Dispose() }
                                }
                                if ($shardFile -and (Test-Path -LiteralPath $shardFile -PathType Leaf)) {
                                    $entryValue = (Get-Content -LiteralPath $shardFile -Raw -Encoding UTF8 | ConvertFrom-Json)
                                }
                                elseif (Test-Path -LiteralPath $StatePath -PathType Leaf) {
                                    $stateObj = Get-Content -LiteralPath $StatePath -Raw -Encoding UTF8 | ConvertFrom-Json
                                    if ($stateObj -and $stateObj.repos) {
                                        $entry = @($stateObj.repos.PSObject.Properties | Where-Object { $_.Name -eq $key }) | Select-Object -First 1
                                        if ($entry) { $entryValue = $entry.Value }
                                    }
                                }
                                if ($entryValue -and $entryValue.status -eq 'ok' -and
                                    $entryValue.commit -eq $localSha -and $entryValue.remoteCommit -eq $remoteSha) {
                                    $status = 'skipped'
                                    $message = 'resume: already synced at recorded commit'
                                }
                            } catch { }
                        }

                        if ($PullMode -ne 'fetch' -and $status -eq 'ok') {
                            # A repository with no upstream is not broken - it simply
                            # has nothing to pull. Reporting it as an error made the
                            # whole batch red for a benign, common state.
                            $hasUpstream = -not [string]::IsNullOrWhiteSpace($upstreamName)
                            if (-not $hasUpstream) {
                                $status = 'skipped'
                                $message = 'no upstream configured'
                            }
                        }

                        # Dry run stops after fetch: nothing is moved, but a
                        # real network round trip still happened.
                        if ($status -eq 'ok' -and $DryRun) {
                            $status = 'skipped'
                            $message = 'dry-run: fetch only'
                        }

                        # Push mode is the mirror of pull: same upstream
                        # requirement, same explicit verdict.
                        if ($status -eq 'ok' -and $DoPush) {
                            $pushOut = & git -C $RepoPath push 2>&1
                            $code = $LASTEXITCODE
                            if ($code -ne 0) {
                                $status = 'error'
                                $message = (($pushOut | ForEach-Object { "$_" }) -join ' ').Trim()
                                if (-not $message) { $message = 'git push failed' }
                            }
                            else {
                                $message = 'pushed'
                            }
                        }

                        if ($status -eq 'ok' -and -not $DoPush) {
                            switch ($PullMode) {
                                'ff-only' {
                                    $out = & git -C $RepoPath pull --ff-only 2>&1
                                    $code = $LASTEXITCODE
                                }
                                'rebase' {
                                    $out = & git -C $RepoPath pull --rebase 2>&1
                                    $code = $LASTEXITCODE
                                }
                                'fetch' {
                                    $message = 'fetch only (pull disabled)'
                                }
                                default {
                                    $message = "unknown pullMode '$PullMode', fetch only"
                                }
                            }

                            if ($code -ne 0) {
                                $status = 'error'
                                $message = (($out | ForEach-Object { "$_" }) -join ' ').Trim()
                                if (-not $message) { $message = 'git pull failed' }
                            }
                            elseif (-not $message) {
                                $message = 'up to date'
                            }
                        }
                    }
                }
            }
        }
    }
    catch {
        $status = 'error'
        $code = 1
        $message = $_.Exception.Message
    }

    $sw.Stop()
    [pscustomobject]@{
        Repo         = $RepoPath
        Status       = $status
        ExitCode     = $code
        Message      = $message
        Commit       = $localSha
        RemoteCommit = $remoteSha
        DurationSec  = [math]::Round($sw.Elapsed.TotalSeconds, 1)
    }
}

function Start-MultiRepoSync {
    [CmdletBinding()]
    [OutputType([object[]])]
    param(
        [Parameter(Mandatory)][string]$RootRepoPath,
        [string]$ConfigPath = 'gsync.config.json',
        [ValidateRange(1, 64)][int]$MaxParallel = 0,
        [ValidateSet('ff-only', 'rebase', 'fetch')][string]$PullMode = '',
        [ValidateSet('git', 'pipeline')][string]$Mode = '',
        # Overridable so pipeline mode is testable: the real default is the
        # gsync.ps1 next to this module.
        [string]$GsyncScript = '',
        # Push instead of pull. Still requires an upstream, and still reports a
        # per-repo verdict rather than failing silently.
        [switch]$Push,
        # Fetch only: proves connectivity and credentials without moving data.
        [switch]$DryRun,
        [switch]$FailFast
    )

    $cfg = @{}
    if ($ConfigPath -and (Test-Path -LiteralPath $ConfigPath -PathType Leaf)) {
        try {
            $json = Get-Content -LiteralPath $ConfigPath -Raw | ConvertFrom-Json
            if ($json.multiRepo) {
                $mr = $json.multiRepo
                if ($null -ne $mr.maxParallel) { $cfg['MaxParallel'] = [int]$mr.maxParallel }
                if ($mr.pullMode) { $cfg['PullMode'] = [string]$mr.pullMode }
                if ($mr.mode) { $cfg['Mode'] = [string]$mr.mode }
                if ($null -ne $mr.timeoutSec) { $cfg['TimeoutSec'] = [int]$mr.timeoutSec }
                if ($null -ne $mr.retryCount) { $cfg['RetryCount'] = [int]$mr.retryCount }
                if ($null -ne $mr.push) { $cfg['Push'] = [bool]$mr.push }
                if ($null -ne $mr.dryRun) { $cfg['DryRun'] = [bool]$mr.dryRun }
                if ($mr.repoOverrides) { $cfg['RepoOverrides'] = $mr.repoOverrides }
                if ($null -ne $mr.skipDirty) { $cfg['SkipDirty'] = [bool]$mr.skipDirty }
                if ($null -ne $mr.failFast) { $cfg['FailFast'] = [bool]$mr.failFast }
                if ($null -ne $mr.resume) { $cfg['Resume'] = [bool]$mr.resume }
                if ($null -ne $mr.discoveryDepth) { $cfg['DiscoveryDepth'] = [int]$mr.discoveryDepth }
                if ($mr.reportPath) { $cfg['ReportPath'] = [string]$mr.reportPath }
            }
            # The legacy sync.* keys stay honoured, so no committed key is dead.
            if ($json.sync) {
                if (-not $cfg.ContainsKey('MaxParallel') -and $null -ne $json.sync.maxParallelRepos) {
                    $cfg['MaxParallel'] = [int]$json.sync.maxParallelRepos
                }
                if ($null -ne $json.sync.enableParallelSync) {
                    $cfg['ParallelEnabled'] = [bool]$json.sync.enableParallelSync
                }
                if (-not $cfg.ContainsKey('RetryCount') -and $null -ne $json.sync.retryCount) {
                    $cfg['RetryCount'] = [int]$json.sync.retryCount
                }
            }
        }
        catch { }
    }

    if ($MaxParallel -le 0) {
        if ($cfg['MaxParallel']) { $MaxParallel = [int]$cfg['MaxParallel'] } else { $MaxParallel = 4 }
    }
    if (-not $PullMode) {
        if ($cfg['PullMode']) { $PullMode = [string]$cfg['PullMode'] } else { $PullMode = 'ff-only' }
    }
    if ($Mode) { $cfg['Mode'] = $Mode }
    if ($Push.IsPresent) { $cfg['Push'] = $true }
    if ($DryRun.IsPresent) { $cfg['DryRun'] = $true }
    if (-not $cfg.ContainsKey('Push')) { $cfg['Push'] = $false }
    if (-not $cfg.ContainsKey('DryRun')) { $cfg['DryRun'] = $false }
    if (-not $cfg.ContainsKey('Mode')) { $cfg['Mode'] = 'git' }
    if (-not $cfg.ContainsKey('TimeoutSec')) { $cfg['TimeoutSec'] = 120 }
    if (-not $cfg.ContainsKey('RetryCount')) { $cfg['RetryCount'] = 2 }
    if (-not $cfg.ContainsKey('SkipDirty')) { $cfg['SkipDirty'] = $true }
    if (-not $cfg.ContainsKey('Resume')) { $cfg['Resume'] = $false }
    if (-not $cfg.ContainsKey('DiscoveryDepth')) { $cfg['DiscoveryDepth'] = 1 }
    if (-not $cfg.ContainsKey('ReportPath')) { $cfg['ReportPath'] = '' }
    $cfg['FailFast'] = [bool]($FailFast.IsPresent -or $cfg['FailFast'])
    if ($cfg.ContainsKey('ParallelEnabled') -and -not $cfg['ParallelEnabled']) { $MaxParallel = 1 }

    $repos = @(Get-SyncRepoList -RootRepoPath $RootRepoPath -ConfigPath $ConfigPath -Depth ([int]$cfg['DiscoveryDepth']))
    if ($repos.Count -eq 0) {
        Write-MultiRepoLog "Multi-repo: no git repository found under $RootRepoPath" -Level Warn
        return @()
    }

    # One multi-repo run at a time per workspace root: two concurrent runs can
    # interleave pulls and pushes on the same repositories. A lock whose owner
    # pid is gone is stale and is removed, so a crashed run cannot wedge the
    # workspace forever.
    $lockFile = Join-Path $RootRepoPath '.gsync-multirepo.lock'
    if (Test-Path -LiteralPath $lockFile -PathType Leaf) {
        $raw = Get-Content -LiteralPath $lockFile -Raw -ErrorAction SilentlyContinue
        $lockOwner = 0
        if ($raw) { $null = [int]::TryParse(([string]$raw).Trim(), [ref]$lockOwner) }
        $alive = $false
        if ($lockOwner -gt 0) { $alive = $null -ne (Get-Process -Id $lockOwner -ErrorAction SilentlyContinue) }
        if ($alive) {
            Write-MultiRepoLog "Multi-repo: another run is active (pid $lockOwner); nothing to do" -Level Warn
            return @()
        }
        Remove-Item -LiteralPath $lockFile -Force -ErrorAction SilentlyContinue
    }
    try {
        Set-Content -LiteralPath $lockFile -Value $PID -Encoding ascii
    }
    catch { }

    $gsyncScript = $GsyncScript
    if (-not $gsyncScript) { $gsyncScript = Join-Path (Split-Path -Parent $PSScriptRoot) 'gsync.ps1' }
    $timeoutSec = [int]$cfg['TimeoutSec']
    $retryCount = [int]$cfg['RetryCount']
    $mode = [string]$cfg['Mode']

    Write-MultiRepoLog "Multi-repo: $($repos.Count) repository(ies) | mode=$mode | pullMode=$PullMode | push=$($cfg['Push']) | dryRun=$($cfg['DryRun']) | maxParallel=$MaxParallel | skipDirty=$($cfg['SkipDirty']) | timeout=$timeoutSec s"

    # Per-repository overrides: one repo may need pipeline mode while the rest
    # use plain git. Keys are normalised paths, matched case-insensitively.
    $overrides = @{}
    $sep1 = [System.IO.Path]::DirectorySeparatorChar
    $sep2 = [System.IO.Path]::AltDirectorySeparatorChar
    if ($cfg.ContainsKey('RepoOverrides') -and $cfg['RepoOverrides']) {
        foreach ($prop in $cfg['RepoOverrides'].PSObject.Properties) {
            if (-not $prop.Value) { continue }
            $ovKey = ([string]$prop.Name).TrimEnd($sep1, $sep2).ToLowerInvariant()
            $overrides[$ovKey] = $prop.Value
        }
    }

    $results = New-Object System.Collections.Generic.List[object]
    # Trace the whole multi-repo run as one span so the per-repo children can be
    # correlated. Best effort: telemetry must never break a sync.
    $spanId = ''
    if (Get-Command Start-SyncSpan -ErrorAction SilentlyContinue) {
        try {
            $span = Start-SyncSpan -Name 'multiRepo.sync' -Kind internal -Attributes @{ repos = [string]$repos.Count }
            if ($span -and $span.spanId) { $spanId = [string]$span.spanId }
        }
        catch { $spanId = '' }
    }
    # A runspace pool, not one Start-Job per repository: a Start-Job runspace
    # (effectively a child process) per repo does not scale to large batches,
    # because spawn/serialise cost dwarfs the git work. A pool reuses a fixed
    # number of runspaces (MaxParallel), so hundreds of repositories cost the
    # same as MaxParallel workers. The worker scriptblock is self-contained, so
    # it runs unchanged inside a pool runspace.
    $jobs = @()
    # A fixed 10-minute ceiling broke large batches; derive it from the
    # configured per-repo timeout, the concurrency and the batch size. It is a
    # hard ceiling; each job also has its own per-repo timeout below.
    $statePath = Join-Path $RootRepoPath '.gsync-multirepo.state.json'
    $deadlineMinutes = [math]::Max(5, [math]::Ceiling(([int]$cfg['TimeoutSec'] * $repos.Count) / ([math]::Max(1, [int]$MaxParallel) * 60)) + 2)
    $deadline = (Get-Date).AddMinutes($deadlineMinutes)

    $pool = [RunspaceFactory]::CreateRunspacePool(1, [int]$MaxParallel)
    $pool.Open()
    try {
        foreach ($repo in $repos) {
            if ($cfg['FailFast'] -and @($results | Where-Object { $_.Status -eq 'error' }).Count -gt 0) { break }
            $repoMode = $mode
            $repoPull = $PullMode
            $repoKey = ([string]$repo).TrimEnd($sep1, $sep2).ToLowerInvariant()
            # A basename override is machine-independent: the same config can be
            # committed and used from another checkout with a different drive/root.
            $baseKey = ([string](Split-Path -Leaf ([string]$repo))).ToLowerInvariant()
            $ov = $null
            if ($overrides.ContainsKey($repoKey)) { $ov = $overrides[$repoKey] }
            elseif ($overrides.ContainsKey($baseKey)) { $ov = $overrides[$baseKey] }
            $repoStepsJson = ''
            $repoPluginsJson = ''
            if ($ov) {
                if ($ov.mode) { $repoMode = [string]$ov.mode }
                if ($ov.pullMode) { $repoPull = [string]$ov.pullMode }
                if ($ov.steps) { $repoStepsJson = [string]($ov.steps | ConvertTo-Json -Depth 8 -Compress) }
                if ($ov.plugins) { $repoPluginsJson = [string]($ov.plugins | ConvertTo-Json -Depth 8 -Compress) }
            }
            $ps = [PowerShell]::Create()
            $ps.RunspacePool = $pool
            $null = $ps.AddScript($script:SyncOneRepo)
            $null = $ps.AddArgument($repo)
            $null = $ps.AddArgument($repoPull)
            $null = $ps.AddArgument([bool]$cfg['SkipDirty'])
            $null = $ps.AddArgument($repoMode)
            $null = $ps.AddArgument($gsyncScript)
            $null = $ps.AddArgument($retryCount)
            $null = $ps.AddArgument([bool]$cfg['Push'])
            $null = $ps.AddArgument([bool]$cfg['DryRun'])
            $null = $ps.AddArgument($statePath)
            $null = $ps.AddArgument([bool]$cfg['Resume'])
            $null = $ps.AddArgument($repoStepsJson)
            $null = $ps.AddArgument($repoPluginsJson)
            $jobs += [PSCustomObject]@{ PowerShell = $ps; Handle = $ps.BeginInvoke(); Repo = $repo; Start = (Get-Date) }
        }

        # Drain: collect finished jobs, enforce a per-repo timeout and the overall
        # deadline. A hung fetch/pull used to block the whole batch forever.
        $pending = @($jobs)
        while ($pending.Count -gt 0) {
            $still = @()
            foreach ($j in $pending) {
                if ($j.Handle.IsCompleted) {
                    try {
                        foreach ($item in @($j.PowerShell.EndInvoke($j.Handle))) { $results.Add($item) }
                    }
                    catch {
                        $results.Add([pscustomobject]@{
                                Repo = [string]$j.Repo; Status = 'error'; ExitCode = 1
                                Message = $_.Exception.Message; DurationSec = 0
                            })
                    }
                    finally { $j.PowerShell.Dispose() }
                }
                elseif (((Get-Date) - $j.Start).TotalSeconds -gt $timeoutSec -or (Get-Date) -gt $deadline) {
                    try { $j.PowerShell.Stop() } catch { }
                    $results.Add([pscustomobject]@{
                            Repo = [string]$j.Repo; Status = 'error'; ExitCode = -1
                            Message = "timed out after $timeoutSec s"; DurationSec = $timeoutSec
                        })
                    $j.PowerShell.Dispose()
                }
                else {
                    $still += $j
                }
            }
            $pending = @($still)
            if ($pending.Count -gt 0) { Start-Sleep -Milliseconds 100 }
        }
    }
    finally {
        $pool.Close()
        $pool.Dispose()
    }

    Remove-Item -LiteralPath $lockFile -Force -ErrorAction SilentlyContinue

    # Durable per-repo state enables resume on the next run, and the report is
    # the auditable artifact for this batch (one verdict per repository).
    try {
        $state = [ordered]@{ version = 1; updatedAt = (Get-Date).ToString('o'); repos = [ordered]@{} }
        # Per-repo shards let each worker read only its own file on resume
        # (O(1) in repo count). The aggregate file is still written for backward
        # compatibility and as the human-readable batch artifact.
        $shardDir = Join-Path $RootRepoPath '.gsync-multirepo.state.d'
        if (-not (Test-Path -LiteralPath $shardDir -PathType Container)) { New-Item -ItemType Directory -Path $shardDir -Force | Out-Null }
        foreach ($r in $results) {
            if ($r.Status -ne 'ok') { continue }
            $key = ([string]$r.Repo).TrimEnd($sep1, $sep2).ToLowerInvariant()
            $record = [ordered]@{
                status       = $r.Status
                commit       = [string]$r.Commit
                remoteCommit = [string]$r.RemoteCommit
                checkedAt    = (Get-Date).ToString('o')
            }
            $state.repos[$key] = $record
            try {
                $sha = [System.Security.Cryptography.SHA256]::Create()
                try {
                    $hash = $sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($key))
                    $shardName = ([System.BitConverter]::ToString($hash) -replace '-', '').Substring(0, 16).ToLowerInvariant() + '.json'
                } finally { $sha.Dispose() }
                $record | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath (Join-Path $shardDir $shardName) -Encoding UTF8
            } catch { }
        }
        $state | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $statePath -Encoding UTF8
        $reportPath = [string]$cfg['ReportPath']
        if ($reportPath) {
            if (-not [System.IO.Path]::IsPathRooted($reportPath)) { $reportPath = Join-Path $RootRepoPath $reportPath }
            $reportDir = Split-Path -Parent $reportPath
            if (-not (Test-Path -LiteralPath $reportDir -PathType Container)) { New-Item -ItemType Directory -Path $reportDir -Force | Out-Null }
            $batchReport = @{}
            $batchReport.generatedAt = (Get-Date).ToString('o')
            $batchReport.root = $RootRepoPath
            $batchReport.pullMode = $PullMode
            $batchReport.push = [bool]$cfg['Push']
            # @($list) throws "Argument types do not match" on a generic
            # List[object] under StrictMode 1.0 in pwsh 7; use ToArray().
            $batchReport.results = $results.ToArray()
            $batchReport | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $reportPath -Encoding UTF8
        }
    } catch { Write-MultiRepoLog "Multi-repo: state/report write failed: $($_.Exception.Message) at $($_.InvocationInfo.ScriptLineNumber)" -Level Warn }

    $errors = @($results | Where-Object { $_.Status -eq 'error' })
    $skipped = @($results | Where-Object { $_.Status -eq 'skipped' })
    $ok = @($results | Where-Object { $_.Status -eq 'ok' })

    # Metrics are recorded HERE, not in the worker: a pool runspace has its
    # own Metrics registry, so observations made there die with the runspace.
    if (Get-Command New-SyncMetricHistogram -ErrorAction SilentlyContinue) {
        New-SyncMetricHistogram -Name 'gsync_multirepo_repo_duration_seconds' -Help 'Wall-clock seconds spent on one repository during a multi-repo sync'
        foreach ($name in @('gsync_multirepo_ok_total', 'gsync_multirepo_skipped_total', 'gsync_multirepo_error_total')) {
            New-SyncMetricCounter -Name $name -Help "Multi-repo repositories by verdict ($name)"
        }
        foreach ($r in $results) {
            if ($null -ne $r.DurationSec) {
                # Parentheses are required: in argument mode `[double]$x` is
                # parsed as the literal string, not a cast.
                Add-MetricObservation -Name 'gsync_multirepo_repo_duration_seconds' -Value ([double]$r.DurationSec)
            }
        }
        Add-SyncMetric -Name 'gsync_multirepo_ok_total' -Value $ok.Count
        Add-SyncMetric -Name 'gsync_multirepo_skipped_total' -Value $skipped.Count
        Add-SyncMetric -Name 'gsync_multirepo_error_total' -Value $errors.Count
    }

    $verdictLevel = if ($errors.Count) { 'Error' } else { 'Info' }
    Write-MultiRepoLog ("Multi-repo: {0} ok | {1} skipped | {2} error | {3} not processed" -f `
            $ok.Count, $skipped.Count, $errors.Count, ($repos.Count - $results.Count)) -Level $verdictLevel
    foreach ($e in $errors) { Write-MultiRepoLog ("  ERROR {0} :: {1}" -f $e.Repo, $e.Message) -Level Error }
    foreach ($s in $skipped) { Write-MultiRepoLog ("  SKIP  {0} :: {1}" -f $s.Repo, $s.Message) -Level Warn }

    $result = @($results.ToArray())
    if ($spanId -and (Get-Command End-SyncSpan -ErrorAction SilentlyContinue)) {
        $spanCode = 0
        if ($errors.Count -gt 0) { $spanCode = 2 }
        try { $null = End-SyncSpan -SpanId $spanId -StatusCode $spanCode -StatusMessage "multi-repo: $($ok.Count) ok, $($errors.Count) error" } catch { }
    }
    if ($result.Count -eq 0) { return @() }
    return $result
}

Export-ModuleMember -Function @('Start-MultiRepoSync', 'Get-SyncRepoList')