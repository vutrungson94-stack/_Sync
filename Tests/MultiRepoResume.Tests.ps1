#Requires -Version 5.1
#Requires -Module Pester

# MultiRepoResume.Tests.ps1 — a second run over an unchanged batch must not
# re-fetch/re-pull repos already proven green, and must leave an auditable
# per-repo report. Both behaviours are falsifiable with a local git fixture.

$bootstrapPath = Join-Path $PSScriptRoot '_TestBootstrap.ps1'
if (Test-Path $bootstrapPath) { . $bootstrapPath }
Set-StrictMode -Version 1.0

Describe 'MultiRepo resume and report' {
    BeforeAll {
        $script:Root = (Resolve-Path (Split-Path -Parent $PSScriptRoot)).Path
        Import-Module (Join-Path $script:Root 'Modules/MultiRepo.psm1') -Force -DisableNameChecking -ErrorAction Stop
        $script:Ws = Join-Path $TestDrive 'ws'
        $script:Origin = Join-Path $script:Ws 'origin.git'
        New-Item -ItemType Directory -Path $script:Origin -Force | Out-Null
        $null = git -C $script:Origin init --bare -q 2>&1
        $script:Seed = Join-Path $script:Ws 'seed'
        New-Item -ItemType Directory -Path $script:Seed -Force | Out-Null
        $null = git -C $script:Seed init -q 2>&1
        $null = git -C $script:Seed config user.email 'gtest@invalid' 2>&1
        $null = git -C $script:Seed config user.name 'gtest' 2>&1
        Set-Content -LiteralPath (Join-Path $script:Seed 'README.md') -Value 'v1' -Encoding utf8
        $null = git -C $script:Seed add -A 2>&1
        $null = git -C $script:Seed commit -q -m v1 2>&1
        $null = git -C $script:Seed remote add origin $script:Origin 2>&1
        $null = git -C $script:Seed push -q -u origin HEAD 2>&1
        $script:Clone = Join-Path $script:Ws 'clone'
        $null = git clone -q $script:Origin $script:Clone 2>&1

        $script:ConfigPath = Join-Path $script:Ws 'gsync.config.json'
        @{
            multiRepo = @{
                enabled         = $true
                repos           = @($script:Clone)
                pullMode        = 'ff-only'
                skipDirty       = $true
                maxParallel     = 1
                resume          = $true
                discoveryDepth  = 1
                reportPath      = 'build-reports/multi-repo-report.json'
            }
        } | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $script:ConfigPath -Encoding utf8
        $script:Report = Join-Path $script:Ws 'build-reports/multi-repo-report.json'
    }

    It 'records a green run in the resume state and writes a report' {
        $results = @(Start-MultiRepoSync -RootRepoPath $script:Ws -ConfigPath $script:ConfigPath -MaxParallel 1)
        $results.Count | Should -Be 1
        $results[0].Status | Should -Be 'ok'
        Test-Path -LiteralPath (Join-Path $script:Ws '.gsync-multirepo.state.json') -PathType Leaf | Should -BeTrue
        Test-Path -LiteralPath $script:Report -PathType Leaf | Should -BeTrue
        $report = Get-Content -LiteralPath $script:Report -Raw | ConvertFrom-Json
        @($report.results).Count | Should -Be 1
    }

    It 'skips an unchanged repo on the next run (resume)' {
        $results = @(Start-MultiRepoSync -RootRepoPath $script:Ws -ConfigPath $script:ConfigPath -MaxParallel 1)
        $results.Count | Should -Be 1
        $results[0].Status | Should -Be 'skipped'
        $results[0].Message | Should -Match 'resume'
    }

    It 'does not skip when the remote moved (falsifiability)' {
        Set-Content -LiteralPath (Join-Path $script:Seed 'README.md') -Value 'v2' -Encoding utf8
        $null = git -C $script:Seed add -A 2>&1
        $null = git -C $script:Seed commit -q -m v2 2>&1
        $null = git -C $script:Seed push -q origin HEAD 2>&1
        $results = @(Start-MultiRepoSync -RootRepoPath $script:Ws -ConfigPath $script:ConfigPath -MaxParallel 1)
        $results.Count | Should -Be 1
        $results[0].Status | Should -Not -Be 'skipped'
        $head = [string](& git -C $script:Clone rev-parse HEAD)
        $remote = [string](& git -C $script:Clone rev-parse --verify '@{u}' 2>$null | Select-Object -First 1)
        $head | Should -Be $remote
    }
}
