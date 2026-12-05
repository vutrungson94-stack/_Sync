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

    It 'marks a repository without a remote as skipped, not failed' {
        $soloWs = Join-Path $TestDrive 'solo-ws'
        New-Item -ItemType Directory -Path $soloWs -Force | Out-Null
        $solo = New-GitFixture -Path (Join-Path $soloWs 'solo')
        New-GitCommit -Path $solo -File 'README.md' -Value 'solo' -Message 'solo'
        $cfg = Join-Path $soloWs 'gsync.config.json'
        @{ multiRepo = @{ enabled = $true; pullMode = 'ff-only'; skipDirty = $true } } |
            ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $cfg -Encoding utf8

        $r = @(Start-MultiRepoSync -RootRepoPath $soloWs -ConfigPath $cfg)
        $r.Count | Should -Be 1
        $r[0].Status | Should -Be 'skipped'
        $r[0].Message | Should -Match 'no remote'
    }

    It 'marks a repository whose branch has no upstream as skipped' {
        $bareWs = Join-Path $TestDrive 'bare-ws'
        New-Item -ItemType Directory -Path $bareWs -Force | Out-Null
        $bare = New-GitFixture -Path (Join-Path $bareWs 'origin.git') -Bare
        $seed = New-GitFixture -Path (Join-Path $TestDrive 'bare-seed')
        $null = git -C $seed remote add origin $bare 2>&1
        New-GitCommit -Path $seed -File 'README.md' -Value 'v1' -Message 'v1'
        $null = git -C $seed push -q -u origin HEAD 2>&1

        $clone = Join-Path $bareWs 'clone'
        $null = git clone -q $bare $clone 2>&1
        $null = git -C $clone checkout -q -b local-only 2>&1

        $cfg = Join-Path $bareWs 'gsync.config.json'
        @{ multiRepo = @{ enabled = $true; pullMode = 'ff-only'; skipDirty = $true } } |
            ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $cfg -Encoding utf8

        $r = @(Start-MultiRepoSync -RootRepoPath $bareWs -ConfigPath $cfg)
        $r.Count | Should -Be 1
        $r[0].Status | Should -Be 'skipped'
        $r[0].Message | Should -Match 'no upstream'
    }

    It 'runs a second time after a completed run (lock is released)' {
        $null = Start-MultiRepoSync -RootRepoPath $script:Ws -ConfigPath $script:CfgPath -MaxParallel 2
        Test-Path -LiteralPath (Join-Path $script:Ws '.gsync-multirepo.lock') | Should -BeFalse
        $again = @(Start-MultiRepoSync -RootRepoPath $script:Ws -ConfigPath $script:CfgPath -MaxParallel 2)
        $again.Count | Should -Be 1
    }

    It 'pipeline mode reports ok when the delegated gsync.ps1 exits 0' {
        $pipeWs = Join-Path $TestDrive 'pipe-ws'
        New-Item -ItemType Directory -Path $pipeWs -Force | Out-Null
        $repo = New-GitFixture -Path (Join-Path $pipeWs 'repo')
        New-GitCommit -Path $repo -File 'README.md' -Value 'p1' -Message 'p1'
        $cfg = Join-Path $pipeWs 'gsync.config.json'
        @{ multiRepo = @{ enabled = $true; mode = 'pipeline' } } |
            ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $cfg -Encoding utf8
        $stub = Join-Path $TestDrive 'stub-gsync-ok.ps1'
        Set-Content -LiteralPath $stub -Value 'param($Project) exit 0' -Encoding utf8

        $r = @(Start-MultiRepoSync -RootRepoPath $pipeWs -ConfigPath $cfg -Mode pipeline -GsyncScript $stub)
        $r.Count | Should -Be 1
        $r[0].Status | Should -Be 'ok'
        $r[0].Message | Should -Match 'pipeline'
    }

    It 'pipeline mode reports an error when the delegated gsync.ps1 exits non-zero' {
        $pipeWs2 = Join-Path $TestDrive 'pipe-ws2'
        New-Item -ItemType Directory -Path $pipeWs2 -Force | Out-Null
        $repo = New-GitFixture -Path (Join-Path $pipeWs2 'repo')
        New-GitCommit -Path $repo -File 'README.md' -Value 'p2' -Message 'p2'
        $cfg = Join-Path $pipeWs2 'gsync.config.json'
        @{ multiRepo = @{ enabled = $true; mode = 'pipeline' } } |
            ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $cfg -Encoding utf8
        $stub = Join-Path $TestDrive 'stub-gsync-fail.ps1'
        Set-Content -LiteralPath $stub -Value 'param($Project) exit 3' -Encoding utf8

        $r = @(Start-MultiRepoSync -RootRepoPath $pipeWs2 -ConfigPath $cfg -Mode pipeline -GsyncScript $stub)
        $r.Count | Should -Be 1
        $r[0].Status | Should -Be 'error'
        $r[0].ExitCode | Should -Be 3
    }

    It 'dry run fetches but does not move the clone' {
        $marker = 'd' + (Get-Random)
        New-GitCommit -Path $script:Seed -File 'README.md' -Value $marker -Message "dry $marker"
        $null = git -C $script:Seed push -q origin HEAD 2>&1
        $before = (Get-Content -LiteralPath (Join-Path $script:Clone 'README.md') -Raw).Trim()

        $r = @(Start-MultiRepoSync -RootRepoPath $script:Ws -ConfigPath $script:CfgPath -MaxParallel 2 -DryRun)
        $r[0].Status | Should -Be 'skipped'
        $r[0].Message | Should -Match 'dry-run'
        $after = (Get-Content -LiteralPath (Join-Path $script:Clone 'README.md') -Raw).Trim()
        $after | Should -Be $before
    }

    It 'push mode publishes a local commit to the origin' {
        $pushWs = Join-Path $TestDrive 'push-ws'
        New-Item -ItemType Directory -Path $pushWs -Force | Out-Null
        $bare = New-GitFixture -Path (Join-Path $pushWs 'origin.git') -Bare
        $seed = New-GitFixture -Path (Join-Path $TestDrive 'push-seed')
        $null = git -C $seed remote add origin $bare 2>&1
        New-GitCommit -Path $seed -File 'README.md' -Value 'v1' -Message 'v1'
        $null = git -C $seed push -q -u origin HEAD 2>&1

        $clone = Join-Path $pushWs 'clone'
        $null = git clone -q $bare $clone 2>&1
        New-GitCommit -Path $clone -File 'README.md' -Value 'v2' -Message 'v2'
        $null = git -C $clone config user.email 'gtest@invalid' 2>&1
        $null = git -C $clone config user.name 'gtest' 2>&1
        New-GitCommit -Path $clone -File 'README.md' -Value 'v3' -Message 'v3'

        $cfg = Join-Path $pushWs 'gsync.config.json'
        @{ multiRepo = @{ enabled = $true; push = $true; skipDirty = $true } } |
            ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $cfg -Encoding utf8

        $r = @(Start-MultiRepoSync -RootRepoPath $pushWs -ConfigPath $cfg -MaxParallel 2 -Push)
        $r.Count | Should -Be 1
        $r[0].Status | Should -Be 'ok'
        $r[0].Message | Should -Match 'pushed'
    }

    It 'expands a wildcard repos entry' {
        $globWs = Join-Path $TestDrive 'glob-ws'
        New-Item -ItemType Directory -Path $globWs -Force | Out-Null
        $a = New-GitFixture -Path (Join-Path $globWs 'alpha')
        $b = New-GitFixture -Path (Join-Path $globWs 'beta')
        $cfg = Join-Path $globWs 'gsync.config.json'
        @{ multiRepo = @{ enabled = $true; repos = @((Join-Path $globWs '*')) } } |
            ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $cfg -Encoding utf8

        $repos = @(Get-SyncRepoList -RootRepoPath $globWs -ConfigPath $cfg -Depth 1)
        $repos | Should -Contain $a
        $repos | Should -Contain $b
    }

    It 'honours a per-repository override' {
        $ovWs = Join-Path $TestDrive 'ov-ws'
        New-Item -ItemType Directory -Path $ovWs -Force | Out-Null
        $bare = New-GitFixture -Path (Join-Path $ovWs 'origin.git') -Bare
        $seed = New-GitFixture -Path (Join-Path $TestDrive 'ov-seed')
        $null = git -C $seed remote add origin $bare 2>&1
        New-GitCommit -Path $seed -File 'README.md' -Value 'v1' -Message 'v1'
        $null = git -C $seed push -q -u origin HEAD 2>&1

        $clone = Join-Path $ovWs 'clone'
        $null = git clone -q $bare $clone 2>&1

        $cfg = Join-Path $ovWs 'gsync.config.json'
        @{ multiRepo = @{
                enabled       = $true
                pullMode      = 'ff-only'
                repoOverrides = @{ $clone = @{ pullMode = 'fetch' } }
            } } | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $cfg -Encoding utf8

        $r = @(Start-MultiRepoSync -RootRepoPath $ovWs -ConfigPath $cfg -MaxParallel 2)
        $r.Count | Should -Be 1
        $r[0].Message | Should -Match 'fetch only'
    }

    It 'passes repoOverrides steps/plugins to pipeline mode via overlay' {
        $ovWs2 = Join-Path $TestDrive 'ov-steps-ws'
        New-Item -ItemType Directory -Path $ovWs2 -Force | Out-Null
        $repo2 = New-GitFixture -Path (Join-Path $ovWs2 'repo')
        New-GitCommit -Path $repo2 -File 'README.md' -Value 'ov1' -Message 'ov1'
        $cfg2 = Join-Path $ovWs2 'gsync.config.json'
        @{ multiRepo = @{
                enabled       = $true
                mode          = 'pipeline'
                repoOverrides = @{
                    $repo2 = @{
                        steps   = @{ enabled = $true; paths = @('Steps/custom.ps1') }
                        plugins = @{ enabled = $true; executeLanguagePlugins = $true }
                    }
                }
            } } | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $cfg2 -Encoding utf8
        $stub2 = Join-Path $TestDrive 'stub-gsync-overlay.ps1'
        @'
param($Project, $ConfigOverlay = '')
$overlay = $ConfigOverlay
if (-not $overlay) { $overlay = $env:GSYNC_CONFIG_OVERLAY }
if ($overlay -and (Test-Path -LiteralPath $overlay)) {
    Copy-Item -LiteralPath $overlay -Destination (Join-Path $Project 'overlay.json') -Force
}
exit 0
'@ | Set-Content -LiteralPath $stub2 -Encoding utf8

        $r = @(Start-MultiRepoSync -RootRepoPath $ovWs2 -ConfigPath $cfg2 -Mode pipeline -GsyncScript $stub2)
        $r[0].Status | Should -Be 'ok'
        $overlayCopy = Join-Path $repo2 'overlay.json'
        Test-Path -LiteralPath $overlayCopy | Should -BeTrue
        $overlay = Get-Content -LiteralPath $overlayCopy -Raw | ConvertFrom-Json
        $overlay.steps.paths[0] | Should -Be 'Steps/custom.ps1'
        $overlay.plugins.executeLanguagePlugins | Should -BeTrue
    }

    It 'passes different repoOverrides to two repos in pipeline mode' {
        $wsMulti = Join-Path $TestDrive 'ov-multi-ws'
        New-Item -ItemType Directory -Path $wsMulti -Force | Out-Null
        $repoA = New-GitFixture -Path (Join-Path $wsMulti 'repo-a')
        New-GitCommit -Path $repoA -File 'README.md' -Value 'a1' -Message 'a1'
        $repoB = New-GitFixture -Path (Join-Path $wsMulti 'repo-b')
        New-GitCommit -Path $repoB -File 'README.md' -Value 'b1' -Message 'b1'
        $cfgMulti = Join-Path $wsMulti 'gsync.config.json'
        @{ multiRepo = @{
                enabled       = $true
                mode          = 'pipeline'
                repoOverrides = @{
                    $repoA = @{
                        steps  = @{ enabled = $true; paths = @('Steps/a.ps1') }
                        deploy = @{ enabled = $true; targets = @(@{ name = 'a'; type = 'script'; command = 'echo a' }) }
                    }
                    $repoB = @{
                        plugins     = @{ enabled = $true; executeLanguagePlugins = $true }
                        contentGate = @{ enabled = $true; gateTypes = @('licenseHeader') }
                    }
                }
            } } | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $cfgMulti -Encoding utf8
        $stubMulti = Join-Path $TestDrive 'stub-gsync-overlay-multi.ps1'
        @'
param($Project, $ConfigOverlay = '')
$overlay = $ConfigOverlay
if (-not $overlay) { $overlay = $env:GSYNC_CONFIG_OVERLAY }
if ($overlay -and (Test-Path -LiteralPath $overlay)) {
    Copy-Item -LiteralPath $overlay -Destination (Join-Path $Project 'overlay.json') -Force
}
exit 0
'@ | Set-Content -LiteralPath $stubMulti -Encoding utf8

        $r = @(Start-MultiRepoSync -RootRepoPath $wsMulti -ConfigPath $cfgMulti -Mode pipeline -GsyncScript $stubMulti -MaxParallel 2)
        $r.Count | Should -Be 2
        $r | ForEach-Object { $_.Status | Should -Be 'ok' }

        $overlayA = Get-Content -LiteralPath (Join-Path $repoA 'overlay.json') -Raw | ConvertFrom-Json
        $overlayA.steps.paths[0] | Should -Be 'Steps/a.ps1'
        $overlayA.deploy.targets[0].name | Should -Be 'a'

        $overlayB = Get-Content -LiteralPath (Join-Path $repoB 'overlay.json') -Raw | ConvertFrom-Json
        $overlayB.plugins.executeLanguagePlugins | Should -BeTrue
        $overlayB.contentGate.gateTypes[0] | Should -Be 'licenseHeader'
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