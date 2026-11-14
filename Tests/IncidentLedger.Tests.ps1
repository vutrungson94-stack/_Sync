#Requires -Version 5.1
#Requires -Module Pester
# An SLO needs incidents before it can have an escape-rate or MTTR target. This
# gate validates the feed itself; it deliberately sets no target.

BeforeAll {
    $script:Root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
    $script:Validate = {
        param([string]$Path, [DateTime]$Now, [int]$MaxOpenDays)
        $findings = New-Object System.Collections.Generic.List[string]
        if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return @() }
        $doc = $null
        try { $doc = Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json -ErrorAction Stop }
        catch { return @("incident ledger is not valid JSON") }
        if ([string]$doc.schema -ne 'gsync.incident-ledger.v1') { $findings.Add('unexpected ledger schema') }
        $seen = @{}
        foreach ($inc in @($doc.incidents)) {
            $id = [string]$inc.id
            if ([string]::IsNullOrWhiteSpace($id)) { $findings.Add('incident without id'); continue }
            if ($seen.ContainsKey($id)) { $findings.Add("duplicate incident id: $id") } else { $seen[$id] = $true }
            if ([string]$inc.severity -notmatch '^SEV[1-4]$') { $findings.Add("$id : invalid severity") }
            if ([string]$inc.status -notin @('Open', 'Resolved')) { $findings.Add("$id : invalid status") }
            $opened = $null
            try { $opened = [DateTimeOffset]::Parse([string]$inc.openedAt, [Globalization.CultureInfo]::InvariantCulture).UtcDateTime } catch { $findings.Add("$id : invalid openedAt") }
            if ([string]$inc.status -eq 'Open' -and $opened) {
                if (($Now - $opened).TotalDays -gt $MaxOpenDays) { $findings.Add("$id : open longer than $MaxOpenDays days") }
            }
            if ([string]$inc.status -eq 'Resolved') {
                $resolved = $null
                try { $resolved = [DateTimeOffset]::Parse([string]$inc.resolvedAt, [Globalization.CultureInfo]::InvariantCulture).UtcDateTime } catch { $findings.Add("$id : resolved without valid resolvedAt") }
                if ($opened -and $resolved -and $resolved -lt $opened) { $findings.Add("$id : resolvedAt precedes openedAt") }
                if ($inc.PSObject.Properties.Name -notcontains 'mttrMinutes') { $findings.Add("$id : resolved without mttrMinutes") }
            }
            if ($inc.PSObject.Properties.Name -notcontains 'escaped') { $findings.Add("$id : escaped flag missing") }
        }
        return $findings.ToArray()
    }
}

Describe 'Incident ledger' {
    It 'the committed feed validates' {
        $findings = @(& $script:Validate (Join-Path $script:Root 'Tests/incident-ledger.json') ([datetime]::UtcNow) 30)
        $findings | Should -BeNullOrEmpty -Because ($findings -join '; ')
    }

    It 'fails loudly on a malformed/open-too-long incident (falsifiability)' {
        $tmp = Join-Path $TestDrive 'incidents.json'
        $doc = [ordered]@{
            schema = 'gsync.incident-ledger.v1'
            incidents = @(
                [ordered]@{ id = 'inc-1'; openedAt = ([datetime]::UtcNow.AddDays(-45)).ToString('o'); severity = 'SEV2'; status = 'Open'; escaped = $true; summary = 'stale' },
                [ordered]@{ id = 'inc-2'; openedAt = ([datetime]::UtcNow.AddHours(-2)).ToString('o'); severity = 'SEV9'; status = 'Resolved'; escaped = $true; summary = 'bad' }
            )
        }
        $doc | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $tmp -Encoding UTF8
        $findings = @(& $script:Validate $tmp ([datetime]::UtcNow) 30)
        $findings.Count | Should -BeGreaterThan 0
        ($findings -join '; ') | Should -Match 'inc-1'
        ($findings -join '; ') | Should -Match 'inc-2'
    }
}
