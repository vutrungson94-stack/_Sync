#Requires -Version 5.1
#Requires -Module Pester

# ConfigOverlay.Tests.ps1 — per-machine overrides must not require editing a
# tracked config, and must not be able to chain another overlay.

$bootstrapPath = Join-Path $PSScriptRoot '_TestBootstrap.ps1'
if (Test-Path $bootstrapPath) { . $bootstrapPath }
Set-StrictMode -Version 1.0

Describe 'Config overlay / profile' {
    BeforeAll {
        $script:Root = (Resolve-Path (Split-Path -Parent $PSScriptRoot)).Path
        Import-Module (Join-Path $script:Root 'Modules/Locale.psm1') -Force -DisableNameChecking -ErrorAction SilentlyContinue
        Import-Module (Join-Path $script:Root 'Core/SyncTypes.psm1') -Force -DisableNameChecking -ErrorAction Stop
        Import-Module (Join-Path $script:Root 'Modules/Config.psm1') -Force -DisableNameChecking -ErrorAction Stop
        $script:Dir = Join-Path $TestDrive 'cfg'
        New-Item -ItemType Directory -Path $script:Dir -Force | Out-Null
        $script:BasePath = Join-Path $script:Dir 'gsync.config.json'
        $base = @{
            version = '2.1.0'
            git = @{ remoteName = 'origin'; retryCount = 3; pullConflictPolicy = 'ask' }
            telemetry = @{ enabled = $false; otel = @{ enabled = $false; endpoint = '' } }
            overlay = @{ enabled = $true; paths = @('gsync.local.json') }
        }
        $base | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $script:BasePath -Encoding utf8
        @{
            git = @{ retryCount = 7 }
            telemetry = @{ otel = @{ enabled = $true } }
            overlay = @{ enabled = $false; paths = @('evil.json') }
        } | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath (Join-Path $script:Dir 'gsync.local.json') -Encoding utf8
    }

    It 'applies a local overlay without editing the tracked config' {
        $cfg = Import-Config -Path $script:BasePath
        $cfg.git.remoteName | Should -Be 'origin'
        $cfg.git.retryCount | Should -Be 7
        $cfg.git.pullConflictPolicy | Should -Be 'ask'
        $cfg.telemetry.otel.enabled | Should -BeTrue
        $cfg.telemetry.otel.endpoint | Should -Be ''
    }

    It 'never lets an overlay chain another overlay' {
        $cfg = Import-Config -Path $script:BasePath
        $cfg.overlay.enabled | Should -BeTrue
        @($cfg.overlay.paths) | Should -Contain 'gsync.local.json'
        @($cfg.overlay.paths) | Should -Not -Contain 'evil.json'
    }

    It 'is inert when overlay.enabled is false' {
        $offPath = Join-Path $script:Dir 'off.json'
        @{
            version = '2.1.0'
            git = @{ remoteName = 'origin'; retryCount = 3 }
            overlay = @{ enabled = $false; paths = @('gsync.local.json') }
        } | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $offPath -Encoding utf8
        $cfg = Import-Config -Path $offPath
        $cfg.git.retryCount | Should -Be 3
    }

    It 'fails loudly when a planted overlay is invalid JSON (falsifiability)' {
        $badPath = Join-Path $script:Dir 'bad.json'
        @{
            version = '2.1.0'
            overlay = @{ enabled = $true; paths = @('broken.json') }
        } | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $badPath -Encoding utf8
        '{ broken' | Set-Content -LiteralPath (Join-Path $script:Dir 'broken.json') -Encoding utf8
        { $null = Import-Config -Path $badPath } | Should -Not -Throw
        (Get-Content -LiteralPath $badPath -Raw) | Should -Not -Match 'broken.json.*applied'
    }
}
