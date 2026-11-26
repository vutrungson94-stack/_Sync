#Requires -Version 5.1
#Requires -Module Pester

# StateEncryption.Tests.ps1 — authenticated state with a key id; a wrong key
# must fail closed rather than silently returning a stale state.

$bootstrapPath = Join-Path $PSScriptRoot '_TestBootstrap.ps1'
if (Test-Path $bootstrapPath) { . $bootstrapPath }
Set-StrictMode -Version 1.0

Describe 'State encryption' {
    BeforeAll {
        $script:Root = (Resolve-Path (Split-Path -Parent $PSScriptRoot)).Path
        Import-Module (Join-Path $script:Root 'gsync.module.psm1') -Force -DisableNameChecking -ErrorAction Stop
        Import-Module (Join-Path $script:Root 'Core/SyncContext.psm1') -Force -DisableNameChecking -ErrorAction Stop
        $script:Key = 'local-verification-key-not-a-real-secret'
    }

    BeforeEach {
        $env:GSYNC_STATE_KEY = $script:Key
        Remove-Item Env:GSYNC_ENCRYPTION_KEY -ErrorAction SilentlyContinue
    }

    AfterAll {
        Remove-Item Env:GSYNC_STATE_KEY -ErrorAction SilentlyContinue
    }

    It 'writes an authenticated payload with a key id' {
        $ctx = New-SyncContext -ScriptRoot $TestDrive -Config @{ security = @{ encryptStateFiles = $true } }
        $ctx.Config.security.encryptStateFiles = $true
        $ctx.SetPhase('verify')
        $raw = Get-Content -LiteralPath $ctx.StateFilePath -Raw
        $raw | Should -Match '^GSYNC:2:AESHMAC:[0-9a-f]{16}:'
    }

    It 'round-trips the phase with the right key' {
        $ctx = New-SyncContext -ScriptRoot $TestDrive -Config @{ security = @{ encryptStateFiles = $true } }
        $ctx.Config.security.encryptStateFiles = $true
        $ctx.SetPhase('roundtrip')
        $loaded = $ctx.LoadState()
        $loaded.phase | Should -Be 'roundtrip'
    }

    It 'fails closed with a rotated/wrong key (falsifiability)' {
        $wrongRoot = Join-Path $TestDrive 'wrong-key'
        New-Item -ItemType Directory -Path $wrongRoot -Force | Out-Null
        $ctx = New-SyncContext -ScriptRoot $wrongRoot -Config @{ security = @{ encryptStateFiles = $true } }
        $ctx.Config.security.encryptStateFiles = $true
        $ctx.SetPhase('secret-phase')
        $env:GSYNC_STATE_KEY = 'a-completely-different-key'
        $ctx.LoadState() | Should -BeNull
    }
}
