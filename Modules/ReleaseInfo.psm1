#Requires -Version 5.1
Set-StrictMode -Version 1.0

# ReleaseInfo.psm1 — single owner for version / commit / branch metadata.
#
# Why: the old root `version.json` was tracked, stale (`branch: master`,
# `commit: ""`) and read by nobody - it was a number that looked like evidence
# without being evidence. This module derives the same facts from the module
# manifest and git at read time, and writes them as a *generated* artifact in
# build-reports/ (gitignored). No human-maintained copy can drift.

function Get-GSyncReleaseInfo {
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param([string]$Root = '')

    if (-not $Root) { $Root = Split-Path -Parent $PSScriptRoot }
    $version = '0.0.0'
    $manifest = Join-Path $Root 'Sync.psd1'
    if (Test-Path -LiteralPath $manifest -PathType Leaf) {
        try {
            $text = Get-Content -LiteralPath $manifest -Raw -Encoding UTF8
            if ($text -match "(?m)^\s*ModuleVersion\s*=\s*'([^']+)'") { $version = $Matches[1] }
        } catch { }
    }

    $commit = ''
    $branch = ''
    $dirty = $false
    try {
        # Do not consult $LASTEXITCODE after a pipeline: a piped native command
        # can leave it unset in a nested scope, and `$null -ne 0` is true - which
        # silently dropped a perfectly good branch name.
        $commit = [string](& git -C $Root rev-parse HEAD 2>$null | Select-Object -First 1)
        if ([string]::IsNullOrWhiteSpace($commit)) { $commit = '' }
        $branch = [string](& git -C $Root rev-parse --abbrev-ref HEAD 2>$null | Select-Object -First 1)
        if ([string]::IsNullOrWhiteSpace($branch)) { $branch = '' }
        $status = @(& git -C $Root status --porcelain 2>$null)
        $dirty = -not [string]::IsNullOrWhiteSpace(($status -join ''))
    } catch { }

    return [PSCustomObject]@{
        Version   = $version
        Commit    = [string]$commit
        Branch    = [string]$branch
        IsDirty   = [bool]$dirty
        Manifest  = $manifest
        Generated = (Get-Date).ToString('o')
    }
}

function Write-GSyncReleaseInfo {
    [CmdletBinding()]
    param(
        [string]$Root = '',
        [string]$OutputDir = ''
    )
    if (-not $Root) { $Root = Split-Path -Parent $PSScriptRoot }
    if (-not $OutputDir) { $OutputDir = Join-Path $Root 'build-reports' }
    if (-not (Test-Path -LiteralPath $OutputDir -PathType Container)) {
        New-Item -ItemType Directory -Path $OutputDir -Force | Out-Null
    }
    $info = Get-GSyncReleaseInfo -Root $Root
    $path = Join-Path $OutputDir 'version.json'
    $info | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $path -Encoding UTF8
    return $path
}

Export-ModuleMember -Function @('Get-GSyncReleaseInfo', 'Write-GSyncReleaseInfo')
