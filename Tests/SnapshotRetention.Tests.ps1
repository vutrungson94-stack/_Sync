#Requires -Version 5.1
#Requires -Module Pester
# Remove-SyncSnapshot existed but had no caller; .sync_snapshots grew unbounded.
# This pins the retention policy that now runs at the end of a sync.

BeforeAll {
    $script:SyncRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
    $null = Import-Module (Join-Path $script:SyncRoot 'gsync.module.psm1') -Force -Global -DisableNameChecking -ErrorAction SilentlyContinue
}

Describe 'Snapshot retention' {
    It 'keeps only the newest snapshots and removes the rest' {
        $dir = Join-Path $TestDrive 'snapshots'
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        $stamps = @('20260101_000001', '20260102_000002', '20260103_000003', '20260104_000004')
        foreach ($stamp in $stamps) {
            $id = "sync_$stamp"
            $snapDir = Join-Path $dir $id
            New-Item -ItemType Directory -Path $snapDir -Force | Out-Null
            [PSCustomObject]@{ Id = $id; Timestamp = $stamp; Label = 'test' } |
                ConvertTo-Json | Set-Content -LiteralPath (Join-Path $snapDir 'snapshot.json') -Encoding UTF8
        }
        $removed = Prune-SyncSnapshots -MaxSnapshots 2 -RetentionDays 3650 -SnapshotsDir $dir
        $removed | Should -Be 2
        @(Get-ChildItem -LiteralPath $dir -Directory).Count | Should -Be 2
        @(Get-SyncSnapshots -SnapshotsDir $dir).Count | Should -Be 2
    }
}
