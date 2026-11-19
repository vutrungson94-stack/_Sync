#Requires -Version 5.1
#Requires -Module Pester

# MultiRepo.Tests.ps1
#
# These tests pin the invariant that the old placeholder could not satisfy:
# a repo is only "synced" when git actually moved it. The previous module
# returned @{ Status = 'Synced' } from an empty job, so a green run proved
# nothing. Every assertion here can fail against a real git fixture.

$bootstrapPath = Join-Path $PSScriptRoot '_TestBootstrap.ps1'
if (Test-Path $bootstrapPath) { . $bootstrapPath }
Set-StrictMode -Version 1.0

Describe 'MultiRepo' {

    BeforeAll {
        $script:SyncRoot = (Resolve-Path (Split-Path -Parent $PSScriptRoot)).Path
        $script:ModPath = Join-Path $script:SyncRoot 'Modules/MultiRepo.psm1'
        Import-Module $script:ModPath -Force -DisableNameChecking -ErrorAction Stop

        function script:New-GitFixture {
            param([string]$Path, [switch]$Bare)
            New-Item -ItemType Directory -Path $Path -Force | Out-Null
            if ($Bare) {
                $null = git -C $Path init --bare -q 2>&1
            }
            else {
                $null = git -C $Path init -q 2>&1
                $null = git -C $Path config user.email 'gtest@invalid' 2>&1
                $null = git -C $Path config user.name 'gtest' 2>&1
                $null = git -C $Path config commit.gpgsign false 2>&1
            }
            return $Path
        }

        function script:New-GitCommit {
            param([string]$Path, [string]$File, [string]$Value, [string]$Message)
            Set-Content -LiteralPath (Join-Path $Path $File) -Value $Value -Encoding utf8
            $null = git -C $Path add -A 2>&1
            $null = git -C $Path commit -q -m $Message 2>&1
        }

        # origin (bare) -> seed (has upstream) -> clone (what we sync)
        $script:Ws = Join-Path $TestDrive 'ws'
        $script:Origin = New-GitFixture -Path (Join-Path $script:Ws 'origin.git') -Bare
        $script:Seed = New-GitFixture -Path (Join-Path $TestDrive 'seed')
        $null = git -C $script:Seed remote add origin $script:Origin 2>&1
        New-GitCommit -Path $script:Seed -File 'README.md' -Value 'v1' -Message 'v1'
        $null = git -C $script:Seed push -q -u origin HEAD 2>&1

        $script:Clone = Join-Path $script:Ws 'clone'
        $null = git clone -q $script:Origin $script:Clone 2>&1

        # one commit ahead in origin, so the clone starts behind
        New-GitCommit -Path $script:Seed -File 'README.md' -Value 'v2' -Message 'v2'
        $null = git -C $script:Seed push -q origin HEAD 2>&1

        $script:CfgPath = Join-Path $script:Ws 'gsync.config.json'
        @{ multiRepo = @{ enabled = $true; pullMode = 'ff-only'; skipDirty = $true; maxParallel = 2 } } |
            ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $script:CfgPath -Encoding utf8
    }

    It 'exports Start-MultiRepoSync' {
        Get-Command Start-MultiRepoSync -ErrorAction SilentlyContinue | Should -Not -BeNullOrEmpty
    }

    It 'exports Get-SyncRepoList' {
        Get-Command Get-SyncRepoList -ErrorAction SilentlyContinue | Should -Not -BeNullOrEmpty
    }

    It 'Get-SyncRepoList returns empty when the path is not a container' {
        $repos = Get-SyncRepoList -RootRepoPath (New-TemporaryFile)
        $repos | Should -BeNullOrEmpty
    }

    It 'discovers the nested git repository and skips the bare origin' {
        $repos = @(Get-SyncRepoList -RootRepoPath $script:Ws -ConfigPath $script:CfgPath -Depth 1)
        $repos | Should -Contain $script:Clone
        ($repos | Where-Object { $_ -like '*origin.git*' }) | Should -BeNullOrEmpty
    }

    It 'returns absolute paths only' {
        foreach ($r in Get-SyncRepoList -RootRepoPath $script:Ws -ConfigPath $script:CfgPath) {
            [System.IO.Path]::IsPathRooted($r) | Should -BeTrue
        }
    }

    It 'reports one result per discovered repository' {
        $results = @(Start-MultiRepoSync -RootRepoPath $script:Ws -ConfigPath $script:CfgPath -MaxParallel 2)
        $results.Count | Should -Be 1
        $results[0].Repo | Should -Be $script:Clone
    }

    It 'actually moves the clone forward (no fake success)' {
        # Self-contained: an earlier It already synced this clone, so the test
        # creates its own "behind" state instead of assuming README is at v1.
        $marker = 'v' + (Get-Random)
        New-GitCommit -Path $script:Seed -File 'README.md' -Value $marker -Message "bump $marker"
        $null = git -C $script:Seed push -q origin HEAD 2>&1
        $null = Start-MultiRepoSync -RootRepoPath $script:Ws -ConfigPath $script:CfgPath -MaxParallel 2
        $after = (Get-Content -LiteralPath (Join-Path $script:Clone 'README.md') -Raw).Trim()
        $after | Should -Be $marker
    }

    It 'reports ok for a clean repository that was up to date' {
        $null = Start-MultiRepoSync -RootRepoPath $script:Ws -ConfigPath $script:CfgPath -MaxParallel 2
        $again = @(Start-MultiRepoSync -RootRepoPath $script:Ws -ConfigPath $script:CfgPath -MaxParallel 2)
        $again[0].Status | Should -Be 'ok'
        $again[0].ExitCode | Should -Be 0
    }

    It 'marks a dirty repository as skipped instead of touching it' {
        Set-Content -LiteralPath (Join-Path $script:Clone 'README.md') -Value 'dirty' -Encoding utf8
        $results = @(Start-MultiRepoSync -RootRepoPath $script:Ws -ConfigPath $script:CfgPath -MaxParallel 2)
        $results[0].Status | Should -Be 'skipped'
        $results[0].Message | Should -Match 'dirty'
        (Get-Content -LiteralPath (Join-Path $script:Clone 'README.md') -Raw).Trim() | Should -Be 'dirty'
        $null = git -C $script:Clone checkout -- . 2>&1
    }

    It 'never invents a status outside the known set' {
        $results = @(Start-MultiRepoSync -RootRepoPath $script:Ws -ConfigPath $script:CfgPath -MaxParallel 2)
        foreach ($r in $results) { $r.Status | Should -BeIn @('ok', 'skipped', 'error') }
    }

    It 'never discovers a directory without .git' {
        $plain = Join-Path $script:Ws 'plain'
        New-Item -ItemType Directory -Path $plain -Force | Out-Null
        $repos = @(Get-SyncRepoList -RootRepoPath $script:Ws -ConfigPath $script:CfgPath -Depth 1)
        $repos | Should -Not -Contain $plain
    }
}