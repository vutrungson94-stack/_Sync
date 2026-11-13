#Requires -Version 5.1

# ============================================================================
# gsync - Sync System
# Copyright (c) 2026 Vu Trung Son (vutrungson94@gmail.com)
# Licensed under the MIT License. See LICENSE file for details.
# ============================================================================
# CarGate.Tests.ps1 - the CAR queue does not accumulate stale open records.
#
# Run-Tests.ps1 opens a corrective-action record automatically for every
# failing test. A CAR left open for longer than the disposition budget is a
# review debt the process owes; this gate fails on it.
#
# On a fresh checkout (CI) the car directory does not exist (Tests/TestResults/
# is gitignored), so this gate is local by design. The fixture below proves it
# FAILS LOUDLY on a stale record instead of passing vacuously.
# ============================================================================

Set-StrictMode -Version 1.0

Describe 'CAR queue (Tests/TestResults/car)' {
    BeforeAll {
        $script:GateFn = {
            param([string]$Dir, [DateTime]$Now, [int]$MaxOpenAgeDays)
            $stale = New-Object System.Collections.Generic.List[string]
            if (-not (Test-Path -LiteralPath $Dir -PathType Container)) { return @() }
            foreach ($item in @(Get-ChildItem -LiteralPath $Dir -Filter 'car-*.json' -File -ErrorAction SilentlyContinue)) {
                $car = $null
                try { $car = Get-Content -LiteralPath $item.FullName -Raw -Encoding UTF8 | ConvertFrom-Json -ErrorAction Stop }
                catch { $stale.Add("$($item.Name): unparsable CAR record"); continue }
                $st = ''
                if ($car.PSObject.Properties.Name -contains 'Status') { $st = [string]$car.Status }
                if ($st -ne 'Open') { continue }
                $ts = $null
                if ($car.PSObject.Properties.Name -contains 'Timestamp' -and $car.Timestamp) {
                    try { $ts = ([DateTimeOffset]::Parse([string]$car.Timestamp, [Globalization.CultureInfo]::InvariantCulture)).UtcDateTime } catch { $ts = $null }
                }
                if ($null -eq $ts) { $ts = (Get-Item -LiteralPath $item.FullName).LastWriteTimeUtc }
                if (($Now - $ts).TotalDays -gt $MaxOpenAgeDays) { $stale.Add("$($item.Name): Open since $($ts.ToString('u'))") }
            }
            return $stale.ToArray()
        }
        $script:Fixtures = New-Object System.Collections.Generic.List[string]
    }

    AfterAll {
        foreach ($f in $script:Fixtures) { Remove-Item -LiteralPath $f -Force -Recurse -ErrorAction SilentlyContinue }
    }

    It 'no open CAR record outlives the disposition budget' {
        $dir = Join-Path (Split-Path -Parent $PSScriptRoot) 'TestResults'
        $dir = Join-Path $dir 'car'
        $dir = [System.IO.Path]::GetFullPath($dir)
        $findings = @(& $script:GateFn $dir ([datetime]::UtcNow) 14)
        $findings | Should -BeNullOrEmpty -Because ($findings -join '; ')
    }

    It 'the gate fails loudly on a stale open record (falsifiability)' {
        $tmp = Join-Path ([System.IO.Path]::GetTempPath()) ('gsync-car-' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $tmp -Force | Out-Null
        try {
            $car = [ordered]@{ Schema = 'car.record.v1'; Id = 'test'; Timestamp = ([datetime]::UtcNow.AddDays(-30)).ToString('o'); Status = 'Open'; Suggestion = 'test' }
            $car | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $tmp 'car-stale.json') -Encoding UTF8
            $found = @(& $script:GateFn $tmp ([datetime]::UtcNow) 14)
            $found.Count | Should -BeGreaterThan 0 -Because 'a stale open CAR must raise a finding; a detector that cannot fail is dead weight'
            ($found -join '; ') | Should -Match 'car-stale'

            $car.Status = 'Resolved'
            $car | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $tmp 'car-clean.json') -Encoding UTF8
            Remove-Item -LiteralPath (Join-Path $tmp 'car-stale.json') -Force
            $foundClean = @(& $script:GateFn $tmp ([datetime]::UtcNow) 14)
            $foundClean.Count | Should -Be 0
        } finally {
            Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}
