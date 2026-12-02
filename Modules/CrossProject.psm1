#Requires -Version 5.1
Set-StrictMode -Version 1.0

# CrossProject.psm1 — measures adoption of the same ratchet in OTHER repos.
# It is deliberately report-only: it never writes into a project it measures.
# L5 cross-project evidence requires another owner's baseline, not _Sync's
# word about that project.

function Get-GSyncProjectAdoption {
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param([Parameter(Mandatory)][string]$ProjectPath)
    if (-not (Test-Path -LiteralPath $ProjectPath -PathType Container)) {
        return [PSCustomObject]@{
            Project = [string]$ProjectPath; Status = 'missing'; TestsTotal = 0
            Floors = @{}; CiJobs = 0; Baseline = $false
        }
    }
    $name = [string](Split-Path -Leaf ([string]$ProjectPath))
    $baselinePath = Join-Path $ProjectPath 'Tests/process-baseline.json'
    $hasBaseline = Test-Path -LiteralPath $baselinePath -PathType Leaf
    $testsTotal = 0
    $floors = @{}
    if ($hasBaseline) {
        try {
            $b = Get-Content -LiteralPath $baselinePath -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($b.core -and $b.core.testsTotal) { $testsTotal = [int]$b.core.testsTotal }
            if ($b.adoptionFloor) {
                foreach ($p in $b.adoptionFloor.PSObject.Properties) { $floors[[string]$p.Name] = [double]$p.Value.minAdoption }
            }
        } catch { }
    }
    $ciJobs = 0
    $wfDir = Join-Path $ProjectPath '.github/workflows'
    if (Test-Path -LiteralPath $wfDir -PathType Container) {
        foreach ($wf in Get-ChildItem -LiteralPath $wfDir -File -ErrorAction SilentlyContinue) {
            $ciJobs += @(Select-String -LiteralPath $wf.FullName -Pattern '^\s*runs-on:' -ErrorAction SilentlyContinue).Count
        }
    }
    $status = 'none'
    if ($hasBaseline -and $floors.Count -ge 3 -and $ciJobs -gt 0) { $status = 'adopted' }
    elseif ($hasBaseline) { $status = 'partial' }
    return [PSCustomObject]@{
        Project = $name
        Path    = $ProjectPath
        Status  = $status
        TestsTotal = $testsTotal
        Floors  = $floors
        CiJobs  = $ciJobs
        Baseline = $hasBaseline
    }
}

function Export-GSyncCrossProjectReport {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string[]]$Projects = @(),
        [Parameter(Mandatory)][string]$OutputPath,
        [string]$ToolRoot = ''
    )
    $results = @()
    foreach ($p in @($Projects)) {
        $resolved = [string]$p
        if ($ToolRoot -and -not [System.IO.Path]::IsPathRooted($resolved)) { $resolved = Join-Path $ToolRoot $resolved }
        $results += Get-GSyncProjectAdoption -ProjectPath $resolved
    }
    $report = @{
        generatedAt = (Get-Date).ToString('o')
        owner = 'gsync'
        note = 'Report-only measurement of other repositories; each owner must ratify its own baseline.'
        summary = @{
            total = $results.Count
            adopted = @($results | Where-Object { $_.Status -eq 'adopted' }).Count
            partial = @($results | Where-Object { $_.Status -eq 'partial' }).Count
            none = @($results | Where-Object { $_.Status -in @('none', 'missing') }).Count
        }
        projects = @($results)
    }
    $dir = Split-Path -Parent $OutputPath
    if ($dir -and -not (Test-Path -LiteralPath $dir -PathType Container)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $report | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $OutputPath -Encoding UTF8
    return $report
}

Export-ModuleMember -Function @('Get-GSyncProjectAdoption', 'Export-GSyncCrossProjectReport', 'Test-GSyncCrossProjectValidation')

function Test-GSyncCrossProjectValidation {
    <#
    .SYNOPSIS
        Validate cross-project sync references in gsync.config.json.
    .DESCRIPTION
        Checks the crossProject section of gsync.config.json: every referenced
        project path must exist on disk, must contain a gsync.ps1 entry point,
        and its process-baseline.json (if present) must have at least one
        adoption floor class. Returns findings for any invalid reference.
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)][string]$ConfigPath,
        [string]$ToolRoot = ''
    )
    if (-not $ToolRoot) { $ToolRoot = Split-Path -Parent $PSScriptRoot }
    $config = Get-Content -LiteralPath $ConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json
    $cp = $config.crossProject
    if (-not $cp -or -not $cp.enabled) {
        return [PSCustomObject]@{ Schema = 'gsync.cross-project-validation.v1'; Enabled = $false; Findings = @(); Valid = $true; ProjectsChecked = 0 }
    }
    $projects = @($cp.projects)
    $findings = @()
    $checked = 0

    foreach ($p in $projects) {
        $resolved = [string]$p
        if ($ToolRoot -and -not [System.IO.Path]::IsPathRooted($resolved)) { $resolved = Join-Path $ToolRoot $resolved }
        $checked++

        if (-not (Test-Path -LiteralPath $resolved -PathType Container)) {
            $findings += [PSCustomObject]@{ Project = $p; ResolvedPath = $resolved; Issue = 'project directory does not exist'; Severity = 'error' }
            continue
        }

        $gsyncPs1 = Join-Path $resolved 'gsync.ps1'
        if (-not (Test-Path -LiteralPath $gsyncPs1 -PathType Leaf)) {
            $findings += [PSCustomObject]@{ Project = $p; ResolvedPath = $resolved; Issue = 'no gsync.ps1 entry point'; Severity = 'error' }
            continue
        }

        $baselinePath = Join-Path $resolved 'Tests/process-baseline.json'
        if (Test-Path -LiteralPath $baselinePath -PathType Leaf) {
            try {
                $b = Get-Content -LiteralPath $baselinePath -Raw -Encoding UTF8 | ConvertFrom-Json
                if (-not $b.adoptionFloor -or $b.adoptionFloor.PSObject.Properties.Count -eq 0) {
                    $findings += [PSCustomObject]@{ Project = $p; ResolvedPath = $resolved; Issue = 'baseline has no adoptionFloor classes'; Severity = 'warning' }
                }
            } catch {
                $findings += [PSCustomObject]@{ Project = $p; ResolvedPath = $resolved; Issue = 'baseline is not valid JSON'; Severity = 'warning' }
            }
        } else {
            $findings += [PSCustomObject]@{ Project = $p; ResolvedPath = $resolved; Issue = 'no process-baseline.json'; Severity = 'info' }
        }
    }

    return [PSCustomObject]@{
        Schema        = 'gsync.cross-project-validation.v1'
        ComputedAtUtc = (Get-Date).ToString('o')
        Enabled       = $true
        ProjectsChecked = $checked
        Findings      = @($findings)
        Valid         = ($findings | Where-Object { $_.Severity -eq 'error' }).Count -eq 0
    }
}
