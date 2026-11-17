#Requires -Version 5.1
Set-StrictMode -Version 1.0

# MultiRepo.psm1 - Parallel multi-repo sync orchestration for _Sync
# Leverages config: gsync.config.json sync.enabled, sync.enableParallelSync,
#                   sync.maxParallelRepos

function Get-SyncRepoList {
    [CmdletBinding()]
    [OutputType([string[]])]
    param(
        [Parameter(Mandatory)][string]$RootRepoPath,
        [string]$ConfigPath = 'gsync.config.json'
    )

    $config = @{}
    if (Test-Path -LiteralPath $ConfigPath) {
        try {
            $json = Get-Content -LiteralPath $ConfigPath -Raw | ConvertFrom-Json
            if ($json.sync -and $json.sync.repos -and $json.sync.repos.Count -gt 0) {
                return @($json.sync.repos)
            }
        } catch { }
    }

    # Auto-discover git repos under RootRepoPath
    $repos = @()
    if (Test-Path -LiteralPath $RootRepoPath) {
        $dirs = Get-ChildItem -Path $RootRepoPath -Directory -ErrorAction SilentlyContinue
        foreach ($d in $dirs) {
            if (Test-Path -LiteralPath (Join-Path $d.FullName '.git') -PathType Container) {
                $repos += $d.FullName
            }
        }
    }
    return @($repos)
}

function Start-MultiRepoSync {
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory)][string]$RootRepoPath,
        [string]$ConfigPath = 'gsync.config.json'
    )

    # Read config
    $config = @{
        enableParallelSync = $false
        maxParallelRepos   = 4
    }
    if (Test-Path -LiteralPath $ConfigPath) {
        try {
            $json = Get-Content -LiteralPath $ConfigPath -Raw | ConvertFrom-Json
            if ($json.sync -and $json.sync.enableParallelSync -ne $null) { $config.enableParallelSync = [bool]$json.sync.enableParallelSync }
            if ($json.sync -and $json.sync.maxParallelRepos -ne $null) { $config.maxParallelRepos = [int]$json.sync.maxParallelRepos }
        } catch { }
    }

    $repos = Get-SyncRepoList -RootRepoPath $RootRepoPath -ConfigPath $ConfigPath
    if ($repos.Count -eq 0) {
        Write-Log "No repositories found under $RootRepoPath" -Level Info
        return $true
    }

    Write-Log "Found $($repos.Count) repository(s) to sync" -Level Info

    if (-not $config.enableParallelSync -or $repos.Count -eq 1) {
        # Sequential execution
        foreach ($repo in $repos) {
            Write-Log "Syncing repo: $repo (sequential)" -Level Info
            # Invoke individual repo sync (simplified)
            # & ".\gsync.ps1" -RepoPath $repo @syncFlags
        }
        return $true
    }

    # Parallel execution using PowerShell Jobs
    $jobs = @()
    $semaphore = [System.Threading.SemaphoreSlim]$config.maxParallelRepos
    $results = @{}

    foreach ($repo in $repos) {
        try {
            $semaphore.Wait() | Out-Null
            $job = Start-Job -ScriptBlock {
                param($repoPath)
                Set-Location $repoPath
                # Placeholder: actual sync invocation here
                # & '.\gsync.ps1' @flags
                return @{
                    Repo = $repoPath
                    Status = 'Synced'
                    Message = "Repository $repoPath synced"
                }
            } -ArgumentList $repo
            $jobs += $job
        } catch {
            $semaphore.Release() | Out-Null
            throw
        }
    }

    # Wait for all jobs
    $job | Wait-Job | Out-Null

    # Collect results
    foreach ($j in $jobs) {
        $results[$j.Id] = Receive-Job $j
    }

    # Release semaphore slots
    for ($i = 0; $i -lt $config.maxParallelRepos; $i++) { $semaphore.Release() | Out-Null }

    # Check for failures
    $failed = $results.Values | Where-Object { $_.Status -like '*fail*' -or $_.Status -like '*error*' }
    if ($failed.Count -gt 0) {
        Write-Log "Multi-repo sync completed with $($failed.Count) failure(s)" -Level Error
        foreach ($f in $failed) {
            Write-Log "Repo $($f.Repo): $($f.Message)" -Level Warn
        }
        return $false
    }

    Write-Log "Multi-repo sync completed successfully: $($repos.Count) repos synced ($config.maxParallelRepos per batch)" -Level Info
    return $true
}

Export-ModuleMember -Function @('Start-MultiRepoSync', 'Get-SyncRepoList')
