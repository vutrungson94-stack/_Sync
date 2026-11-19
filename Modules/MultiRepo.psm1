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
#   per repo  : `git fetch --prune`, then `pull --ff-only` (default),
#               `pull --rebase`, or nothing (`pullMode = fetch`);
#   dirty tree: SKIPPED unless `skipDirty = $false`. Stashing is a
#               data-moving decision and is never done implicitly;
#   the tool root itself is never a target.
#
# The worker scriptblock is self-contained on purpose: a Start-Job runspace
# does not inherit module functions, so it may only use `git` and built-in
# cmdlets. That keeps the sequential and the parallel path byte-identical.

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
                    if (Test-Path -LiteralPath $p) { $list += (Resolve-Path -LiteralPath $p).Path }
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
    # Return the array itself, not a wrapped copy: `return ,$result` around an
    # array produces a nested array, and the caller then iterates a single
    # element that is itself an array (Count = 1, -Contain fails).
    return $result
}

# Self-contained worker: valid in module scope and inside a job runspace.
$script:SyncOneRepo = {
    param([string]$RepoPath, [string]$PullMode, [bool]$SkipDirty)
    Set-StrictMode -Version 1.0
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $status = 'ok'
    $message = ''
    $code = 0
    try {
        if (-not (Test-Path -LiteralPath (Join-Path $RepoPath '.git'))) {
            $status = 'error'
            $code = 1
            $message = 'no .git (file or directory)'
        }
        else {
            $st = & git -C $RepoPath status --porcelain 2>$null
            $dirty = ($LASTEXITCODE -eq 0 -and -not [string]::IsNullOrWhiteSpace(($st -join '')))
            if ($dirty -and $SkipDirty) {
                $status = 'skipped'
                $message = 'working tree dirty'
            }
            else {
                $null = & git -C $RepoPath fetch --prune 2>&1
                if ($LASTEXITCODE -ne 0) {
                    $status = 'error'
                    $code = $LASTEXITCODE
                    $message = 'fetch failed'
                }
                else {
                    $out = @()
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
    catch {
        $status = 'error'
        $code = 1
        $message = $_.Exception.Message
    }
    $sw.Stop()
    [pscustomobject]@{
        Repo        = $RepoPath
        Status      = $status
        ExitCode    = $code
        Message     = $message
        DurationSec = [math]::Round($sw.Elapsed.TotalSeconds, 1)
    }
}

function Start-MultiRepoSync {
    [CmdletBinding()]
    [OutputType([object[]])]
    param(
        [Parameter(Mandatory)][string]$RootRepoPath,
        [string]$ConfigPath = 'gsync.config.json',
        [ValidateRange(1, 16)][int]$MaxParallel = 0,
        [ValidateSet('ff-only', 'rebase', 'fetch')][string]$PullMode = '',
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
                if ($null -ne $mr.skipDirty) { $cfg['SkipDirty'] = [bool]$mr.skipDirty }
                if ($null -ne $mr.failFast) { $cfg['FailFast'] = [bool]$mr.failFast }
            }
            # The legacy sync.* keys stay honoured, so no committed key is dead.
            if ($json.sync) {
                if (-not $cfg.ContainsKey('MaxParallel') -and $null -ne $json.sync.maxParallelRepos) {
                    $cfg['MaxParallel'] = [int]$json.sync.maxParallelRepos
                }
                if ($null -ne $json.sync.enableParallelSync) {
                    $cfg['ParallelEnabled'] = [bool]$json.sync.enableParallelSync
                }
            }
        }
        catch { }
    }

    if ($MaxParallel -le 0) { $MaxParallel = if ($cfg['MaxParallel']) { [int]$cfg['MaxParallel'] } else { 4 } }
    if (-not $PullMode) { $PullMode = if ($cfg['PullMode']) { [string]$cfg['PullMode'] } else { 'ff-only' } }
    if (-not $cfg.ContainsKey('SkipDirty')) { $cfg['SkipDirty'] = $true }
    $cfg['FailFast'] = [bool]($FailFast.IsPresent -or $cfg['FailFast'])
    if ($cfg.ContainsKey('ParallelEnabled') -and -not $cfg['ParallelEnabled']) { $MaxParallel = 1 }

    $repos = @(Get-SyncRepoList -RootRepoPath $RootRepoPath -ConfigPath $ConfigPath)
    if ($repos.Count -eq 0) {
        Write-MultiRepoLog "Multi-repo: no git repository found under $RootRepoPath" -Level Warn
        return @()
    }

    Write-MultiRepoLog "Multi-repo: $($repos.Count) repository(ies) | pullMode=$PullMode | maxParallel=$MaxParallel | skipDirty=$($cfg['SkipDirty'])"

    $results = New-Object System.Collections.Generic.List[object]
    # A plain array, not List[object]: piping a List into Wait-Job binds the
    # list itself to -Job and fails with "Argument types do not match".
    $jobs = @()
    $deadline = (Get-Date).AddMinutes(10)

    foreach ($repo in $repos) {
        if ($cfg['FailFast'] -and @($results | Where-Object { $_.Status -eq 'error' }).Count -gt 0) { break }
        $jobs += Start-Job -ScriptBlock $script:SyncOneRepo -ArgumentList @($repo, $PullMode, [bool]$cfg['SkipDirty'])

        while (@($jobs | Where-Object { $_.State -eq 'NotStarted' -or $_.State -eq 'Running' }).Count -ge $MaxParallel) {
            if ((Get-Date) -gt $deadline) { break }
            Start-Sleep -Milliseconds 200
            $still = @()
            foreach ($j in $jobs) {
                if ($j.State -eq 'NotStarted' -or $j.State -eq 'Running') { $still += $j; continue }
                foreach ($item in @(Receive-Job -Job $j -ErrorAction SilentlyContinue)) { $results.Add($item) }
                Remove-Job -Job $j -Force
            }
            $jobs = $still
        }
    }

    if ($jobs.Count -gt 0) { $null = Wait-Job -Job $jobs -Timeout 600 }
    foreach ($j in $jobs) {
        foreach ($item in @(Receive-Job -Job $j -ErrorAction SilentlyContinue)) { $results.Add($item) }
        Remove-Job -Job $j -Force
    }

    $errors = @($results | Where-Object { $_.Status -eq 'error' })
    $skipped = @($results | Where-Object { $_.Status -eq 'skipped' })
    $ok = @($results | Where-Object { $_.Status -eq 'ok' })

    $verdictLevel = if ($errors.Count) { 'Error' } else { 'Info' }
    Write-MultiRepoLog ("Multi-repo: {0} ok | {1} skipped | {2} error | {3} not processed" -f `
            $ok.Count, $skipped.Count, $errors.Count, ($repos.Count - $results.Count)) -Level $verdictLevel
    foreach ($e in $errors) { Write-MultiRepoLog ("  ERROR {0} :: {1}" -f $e.Repo, $e.Message) -Level Error }
    foreach ($s in $skipped) { Write-MultiRepoLog ("  SKIP  {0} :: {1}" -f $s.Repo, $s.Message) -Level Warn }

    $result = @($results.ToArray())
    if ($result.Count -eq 0) { return @() }
    return $result
}

Export-ModuleMember -Function @('Start-MultiRepoSync', 'Get-SyncRepoList')
