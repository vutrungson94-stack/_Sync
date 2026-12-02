#Requires -Version 5.1
Set-StrictMode -Version 1.0

# ProcessControl.psm1 — honest process-control inputs.
#
# An SLO without incidents is an aspiration. This module never invents an
# incident: it imports only explicit records (GitHub issue JSON exported by
# `gh issue list`), reports "insufficient-data" until enough real records
# exist, and keeps the change-failure signal clearly labelled as CI data, not
# a production escape rate.

function Import-GSyncIncidentFeed {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$InputPath,
        [Parameter(Mandatory)][string]$LedgerPath,
        [switch]$DryRun
    )
    if (-not (Test-Path -LiteralPath $InputPath -PathType Leaf)) { throw (Get-LocaleMessage -Key 'gsync.err.incidentInputMissing' -MessageArgs @($InputPath)) }
    $raw = Get-Content -LiteralPath $InputPath -Raw -Encoding UTF8 | ConvertFrom-Json
    $issues = @()
    if ($raw -is [System.Array]) { $issues = @($raw) }
    elseif ($raw.issues) { $issues = @($raw.issues) }
    elseif ($raw.value) { $issues = @($raw.value) }

    $ledger = [pscustomobject]@{
        schema      = 'gsync.incident-ledger.v1'
        description = 'Append-only incident feed for gsync. Imported from explicit issue records; never fabricated.'
        incidents   = @()
    }
    if (Test-Path -LiteralPath $LedgerPath -PathType Leaf) {
        $existing = Get-Content -LiteralPath $LedgerPath -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($existing) { $ledger = $existing }
    }
    $known = @{}
    foreach ($i in @($ledger.incidents)) { $known[[string]$i.id] = $true }

    $added = 0
    foreach ($issue in $issues) {
        if (-not $issue) { continue }
        $number = if ($issue.number) { [string]$issue.number } else { [string]$issue.id }
        if (-not $number) { continue }
        $id = "gh-$number"
        if ($known.ContainsKey($id)) { continue }
        $labels = @()
        foreach ($l in @($issue.labels)) {
            if ($l -is [string]) { $labels += $l } elseif ($l.name) { $labels += [string]$l.name }
        }
        $severity = 'SEV4'
        foreach ($l in $labels) { if ($l -match '(?i)^sev([1-4])$') { $severity = "SEV$($Matches[1])"; break } }
        $openedAt = [string]$issue.createdAt
        $closedAt = if ($issue.closedAt) { [string]$issue.closedAt } elseif ([string]$issue.state -eq 'CLOSED') { [string]$issue.updatedAt } else { '' }
        $mttr = $null
        if ($openedAt -and $closedAt) {
            try { $mttr = [math]::Round((([datetime]$closedAt) - ([datetime]$openedAt)).TotalMinutes, 1) } catch { $mttr = $null }
        }
        $resolved = -not [string]::IsNullOrWhiteSpace($closedAt)
        $record = [ordered]@{
            id = $id
            openedAt = $openedAt
            severity = $severity
            status = if ($resolved) { 'Resolved' } else { 'Open' }
            escaped = [bool](@($labels | Where-Object { $_ -match '(?i)^escaped$' }).Count -gt 0)
            summary = [string]$issue.title
        }
        if ($resolved) { $record.resolvedAt = $closedAt; $record.mttrMinutes = $mttr }
        $ledger.incidents = @($ledger.incidents) + @([pscustomobject]$record)
        $known[$id] = $true
        $added++
    }
    if (-not $DryRun -and $added -gt 0) {
        $dir = Split-Path -Parent $LedgerPath
        if ($dir -and -not (Test-Path -LiteralPath $dir -PathType Container)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        $ledger | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $LedgerPath -Encoding UTF8
    }
    return [PSCustomObject]@{ Added = $added; Total = @($ledger.incidents).Count; DryRun = [bool]$DryRun }
}

function Get-GSyncIncidentStats {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$LedgerPath, [int]$WindowDays = 90)
    $empty = [PSCustomObject]@{ Total = 0; Resolved = 0; Open = 0; Escaped = 0; EscapeRatePct = $null; MttrP95Minutes = $null; WindowDays = $WindowDays }
    if (-not (Test-Path -LiteralPath $LedgerPath -PathType Leaf)) { return $empty }
    $ledger = Get-Content -LiteralPath $LedgerPath -Raw -Encoding UTF8 | ConvertFrom-Json
    $cutoff = (Get-Date).ToUniversalTime().AddDays(-$WindowDays)
    $items = @($ledger.incidents | Where-Object {
        try { ([datetime]$_.openedAt).ToUniversalTime() -ge $cutoff } catch { $false }
    })
    $resolved = @($items | Where-Object { $_.status -eq 'Resolved' })
    $escaped = @($resolved | Where-Object { $_.escaped })
    $rate = if ($resolved.Count -gt 0) { [math]::Round((100.0 * $escaped.Count / $resolved.Count), 2) } else { $null }
    $mttrs = @($resolved | Where-Object { $null -ne $_.mttrMinutes } | ForEach-Object { [double]$_.mttrMinutes } | Sort-Object)
    $p95 = $null
    if ($mttrs.Count -gt 0) {
        $idx = [math]::Max(0, [math]::Ceiling(0.95 * $mttrs.Count) - 1)
        $p95 = [math]::Round($mttrs[[int]$idx], 1)
    }
    return [PSCustomObject]@{
        Total = $items.Count
        Resolved = $resolved.Count
        Open = @($items | Where-Object { $_.status -eq 'Open' }).Count
        Escaped = $escaped.Count
        EscapeRatePct = $rate
        MttrP95Minutes = $p95
        WindowDays = $WindowDays
    }
}

function Test-GSyncIncidentSlo {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$LedgerPath, $Config = $null)
    if (-not $Config -or -not $Config.slo -or -not $Config.slo.enabled) {
        return [PSCustomObject]@{ Status = 'disabled'; Findings = @(); Stats = $null }
    }
    $minIncidents = if ($Config.slo.minIncidents) { [int]$Config.slo.minIncidents } else { 5 }
    $maxEscape = if ($Config.slo.maxEscapeRatePct) { [double]$Config.slo.maxEscapeRatePct } else { 5.0 }
    $maxMttr = if ($Config.slo.maxMttrMinutes) { [double]$Config.slo.maxMttrMinutes } else { 1440 }
    $windowDays = 90
    if ($Config.slo.windowDays) { $windowDays = [int]$Config.slo.windowDays }
    $stats = Get-GSyncIncidentStats -LedgerPath $LedgerPath -WindowDays $windowDays
    $findings = @()
    if ($stats.Resolved -lt $minIncidents) {
        return [PSCustomObject]@{ Status = 'insufficient-data'; Findings = @("resolved incidents $($stats.Resolved) / $minIncidents required"); Stats = $stats }
    }
    if ($null -ne $stats.EscapeRatePct -and $stats.EscapeRatePct -gt $maxEscape) {
        $findings += "escape rate $($stats.EscapeRatePct)% > $maxEscape%"
    }
    if ($null -ne $stats.MttrP95Minutes -and $stats.MttrP95Minutes -gt $maxMttr) {
        $findings += "MTTR p95 $($stats.MttrP95Minutes) min > $maxMttr min"
    }
    $status = if ($findings.Count -gt 0) { 'violation' } else { 'ok' }
    return [PSCustomObject]@{ Status = $status; Findings = @($findings); Stats = $stats }
}

function Get-GSyncChangeFailureControl {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$HistoryPath, [int]$Window = 30)
    $empty = [PSCustomObject]@{ Rate = $null; Baseline = $null; Upper = $null; OutOfControl = $false; Sample = 0 }
    if (-not (Test-Path -LiteralPath $HistoryPath -PathType Leaf)) { return $empty }
    $history = Get-Content -LiteralPath $HistoryPath -Raw -Encoding UTF8 | ConvertFrom-Json
    $runs = @($history.runs | Where-Object { $_.conclusion -in @('success', 'failure') } | Select-Object -Last $Window)
    if ($runs.Count -lt 10) { return $empty }
    $sample = $runs.Count
    $failures = @($runs | Where-Object { $_.conclusion -eq 'failure' }).Count
    $rate = [math]::Round((100.0 * $failures / $sample), 2)
    $baseline = $history.changeFailureRatePct
    if ($null -eq $baseline) { $baseline = $rate }
    $p = [math]::Max(0.0001, [double]$baseline / 100.0)
    $sigma = [math]::Sqrt($p * (1 - $p) / $sample) * 100
    $upper = [math]::Round(([double]$baseline + 3 * $sigma), 2)
    return [PSCustomObject]@{
        Rate = $rate
        Baseline = [double]$baseline
        Upper = $upper
        OutOfControl = ($rate -gt $upper)
        Sample = $sample
    }
}

function Test-GSyncChangeFailureControl {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$HistoryPath, $Config = $null)
    if (-not $Config -or -not $Config.slo -or -not $Config.slo.enabled) {
        return [PSCustomObject]@{ Status = 'disabled'; Findings = @(); Control = $null }
    }
    $control = Get-GSyncChangeFailureControl -HistoryPath $HistoryPath
    if ($null -eq $control.Rate) {
        return [PSCustomObject]@{ Status = 'insufficient-data'; Findings = @('fewer than 10 non-cancelled CI runs'); Control = $control }
    }
    $findings = @()
    if ($control.OutOfControl) { $findings += "change-failure rate $($control.Rate)% above control limit $($control.Upper)%" }
    if ($Config.slo.maxChangeFailureRatePct -and $control.Rate -gt [double]$Config.slo.maxChangeFailureRatePct) {
        $findings += "change-failure rate $($control.Rate)% above target $($Config.slo.maxChangeFailureRatePct)%"
    }
    $status = if ($findings.Count -gt 0) { 'violation' } else { 'ok' }
    return [PSCustomObject]@{ Status = $status; Findings = @($findings); Control = $control }
}

function Record-GSyncCiFailure {
    <#
    .SYNOPSIS
        Record a CI gate failure by type for the change-failure-by-type metric.
    .DESCRIPTION
        Appends a failure record to Tests/ci-failure-by-type.json. Each record
        carries the run id, conclusion, failure type, and the failing gate name
        so the rate can be recomputed per type. Called by gsync when a gate
        trips during a sync run.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][string]$RunId,
        [string]$FailureType = 'other',
        [string]$GateName = '',
        [string]$Branch = 'main'
    )
    $validTypes = @('syntax', 'secret', 'sbom', 'hook', 'test', 'config', 'supply-chain', 'platform', 'other')
    if ($FailureType -notin $validTypes) { $FailureType = 'other' }

    $doc = @{
        schema      = 'gsync.ci-failure-by-type.v1'
        repo        = '_Sync'
        windowDays  = 90
        generatedAt = (Get-Date).ToString('o')
        source      = 'gsync gate classification'
        runId       = $RunId
        branch      = $Branch
        failureType = $FailureType
        gateName    = $GateName
        conclusion  = 'failure'
    }

    $existing = @()
    if (Test-Path -LiteralPath $Path -PathType Leaf) {
        try { $existing = @(Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json) } catch { $existing = @() }
    }
    $existing = @($existing) + @([pscustomobject]$doc)
    $dir = Split-Path -Parent $Path
    if ($dir -and -not (Test-Path -LiteralPath $dir -PathType Container)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $existing | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $Path -Encoding UTF8
    return [PSCustomObject]@{ Recorded = $true; FailureType = $FailureType; GateName = $GateName }
}

function Get-GSyncChangeFailureByType {
    <#
    .SYNOPSIS
        Compute change-failure rate broken down by failure type.
    .DESCRIPTION
        Reads Tests/ci-failure-by-type.json (or a custom path) and computes per-type
        failure rates over the configured window. Each type's rate is independent;
        a run can fail on multiple types so the aggregate is NOT the sum of types.
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)][string]$Path,
        [int]$WindowDays = 90
    )
    $empty = [PSCustomObject]@{ TotalRuns = 0; Types = @(); AggregateRatePct = $null; GeneratedAt = $null }
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $empty }

    $raw = Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json
    $cutoff = (Get-Date).ToUniversalTime().AddDays(-$WindowDays)
    $records = @($raw | Where-Object {
        try { ([datetime]$_.generatedAt).ToUniversalTime() -ge $cutoff } catch { $false }
    })

    $types = @('syntax', 'secret', 'sbom', 'hook', 'test', 'config', 'supply-chain', 'platform', 'other')
    $typeResults = @()
    foreach ($t in $types) {
        $tr = @($records | Where-Object { $_.failureType -eq $t })
        $total = @($records | Where-Object { $_.totalRuns -ne $null }).Count
        if ($total -eq 0) { $total = @($records | Group-Object runId).Count }
        $rate = if ($total -gt 0) { [math]::Round((100.0 * $tr.Count / $total), 2) } else { 0.0 }
        $typeResults += [PSCustomObject]@{ Type = $t; Failures = $tr.Count; TotalRuns = $total; RatePct = $rate }
    }

    $agg = if ($typeResults.Count -gt 0) { [math]::Round((@($typeResults | ForEach-Object { $_.RatePct }) | Measure-Object -Average).Average, 2) } else { 0.0 }
    return [PSCustomObject]@{
        Schema        = 'gsync.ci-failure-by-type.compute.v1'
        ComputedAtUtc = (Get-Date).ToString('o')
        WindowDays    = $WindowDays
        TotalRuns     = @($records | Group-Object runId).Count
        Types         = @($typeResults | Sort-Object RatePct -Descending)
        AggregateRatePct = $agg
        GeneratedAt   = $raw.generatedAt
    }
}

function Export-GSyncCiFailureByType {
    <#
    .SYNOPSIS
        Export change-failure-by-type data to a JSON report.
    .DESCRIPTION
        Reads the raw failure records and writes a computed report JSON file.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$InputPath,
        [Parameter(Mandatory)][string]$OutputPath,
        [int]$WindowDays = 90
    )
    $result = Get-GSyncChangeFailureByType -Path $InputPath -WindowDays $WindowDays
    $dir = Split-Path -Parent $OutputPath
    if ($dir -and -not (Test-Path -LiteralPath $dir -PathType Container)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $result | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $OutputPath -Encoding UTF8
    return $result
}

Export-ModuleMember -Function @(
    'Import-GSyncIncidentFeed', 'Get-GSyncIncidentStats', 'Test-GSyncIncidentSlo',
    'Get-GSyncChangeFailureControl', 'Test-GSyncChangeFailureControl',
    'Record-GSyncCiFailure', 'Get-GSyncChangeFailureByType', 'Export-GSyncCiFailureByType'
)
