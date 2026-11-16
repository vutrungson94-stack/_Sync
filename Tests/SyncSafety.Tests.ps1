#Requires -Version 5.1
#Requires -Module Pester
# SyncSafety.psm1 - the diverged-sync decision gate had no tests. A wrong
# decision here force-pushes over someone's work or aborts a legitimate sync;
# the decision is deterministic enough to test against a temp repository.

Set-StrictMode -Version 1.0

BeforeAll {
    $script:Root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
    Import-Module (Join-Path $script:Root 'Modules/SyncSafety.psm1') -Force -DisableNameChecking -Scope Global -ErrorAction Stop

    function global:New-SyncSafetyRepo {
        [CmdletBinding()]
        param()
        $tmp = Join-Path ([System.IO.Path]::GetTempPath()) ('gsync-safety-' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $tmp -Force | Out-Null
        & git -C $tmp init -b main --quiet
        & git -C $tmp config user.name 'gsync-test'
        & git -C $tmp config user.email 'gsync-test@example.invalid'
        Set-Content -LiteralPath (Join-Path $tmp 'README.txt') -Value 'seed' -Encoding UTF8
        & git -C $tmp add README.txt
        & git -C $tmp commit -m 'chore: seed' --quiet
        return $tmp
    }
    function global:New-SyncSafetyBranch {
        param([string]$Repo, [string]$Branch, [string]$File, [string]$Subject)
        & git -C $Repo checkout -b $Branch --quiet
        Set-Content -LiteralPath (Join-Path $Repo $File) -Value "content of $File" -Encoding UTF8
        & git -C $Repo add $File
        & git -C $Repo commit -m $Subject --quiet
        & git -C $Repo checkout main --quiet
    }
}

Describe 'Get-GitCommitSnapshot' {
    BeforeEach { $script:repo = New-SyncSafetyRepo }
    AfterEach { Remove-Item -LiteralPath $script:repo -Recurse -Force -ErrorAction SilentlyContinue }

    It 'parses HEAD into a scoreable snapshot' {
        $snap = Get-GitCommitSnapshot -Ref 'HEAD' -RepoRoot $script:repo
        $snap | Should -Not -BeNullOrEmpty
        $snap.Hash | Should -Match '^[0-9a-f]{40}$'
        $snap.Subject | Should -Be 'chore: seed'
        $snap.Conventional | Should -BeTrue
        $snap.FileCount | Should -BeGreaterOrEqual 1
    }
}

Describe 'Compare-GitSyncSides' {
    BeforeEach {
        $script:repo = New-SyncSafetyRepo
    }
    AfterEach {
        Remove-Item -LiteralPath $script:repo -Recurse -Force -ErrorAction SilentlyContinue
    }

    It 'reports Equal when local and remote are the same commit' {
        & git -C $script:repo branch side
        $r = Compare-GitSyncSides -LocalRef 'main' -RemoteRef 'side' -RepoRoot $script:repo
        $r.Relationship | Should -Be 'Equal'
    }

    It 'reports LocalAhead when only local has commits' {
        & git -C $script:repo branch side
        Set-Content -LiteralPath (Join-Path $script:repo 'local-only.txt') -Value 'local work' -Encoding UTF8
        & git -C $script:repo add local-only.txt
        & git -C $script:repo commit -m 'feat: local work' --quiet
        $r = Compare-GitSyncSides -LocalRef 'main' -RemoteRef 'side' -RepoRoot $script:repo
        $r.Relationship | Should -Be 'LocalAhead'
        $r.Recommendation | Should -Be 'LocalAhead'
    }

    It 'reports RemoteAhead when only remote has commits' {
        & git -C $script:repo checkout -b side --quiet
        Set-Content -LiteralPath (Join-Path $script:repo 'remote-only.txt') -Value 'remote work' -Encoding UTF8
        & git -C $script:repo add remote-only.txt
        & git -C $script:repo commit -m 'feat: remote work' --quiet
        & git -C $script:repo checkout main --quiet
        $r = Compare-GitSyncSides -LocalRef 'main' -RemoteRef 'side' -RepoRoot $script:repo
        $r.Relationship | Should -Be 'RemoteAhead'
        $r.Recommendation | Should -Be 'RemoteAhead'
    }

    It 'refuses to auto-resolve a diverged pair with tied quality' {
        New-SyncSafetyBranch -Repo $script:repo -Branch side -File 'remote.txt' -Subject 'chore: remote work'
        Set-Content -LiteralPath (Join-Path $script:repo 'local.txt') -Value 'local work' -Encoding UTF8
        & git -C $script:repo add local.txt
        & git -C $script:repo commit -m 'chore: local work' --quiet
        $r = Compare-GitSyncSides -LocalRef 'main' -RemoteRef 'side' -RepoRoot $script:repo
        $r.Relationship | Should -Be 'Diverged'
        $r.Recommendation | Should -Be 'uncertain'
        $r.Reason | Should -Match 'tied'
    }
}
