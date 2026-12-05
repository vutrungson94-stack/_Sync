#Requires -Version 5.1
#Requires -Module Pester

$bootstrapPath = Join-Path $PSScriptRoot '_TestBootstrap.ps1'
if (Test-Path $bootstrapPath) { . $bootstrapPath }
Set-StrictMode -Version 1.0

Describe 'Hook script and command extension seam' {
    BeforeAll {
        $script:Root = (Resolve-Path (Split-Path -Parent $PSScriptRoot)).Path
        Import-Module (Join-Path $script:Root 'Modules/gsync-Hooks.ps1') -Force -Global -DisableNameChecking -ErrorAction Stop
        $script:Marker = Join-Path $TestDrive 'hook-extension.txt'
        $script:ScriptPath = Join-Path $TestDrive 'hook-script.ps1'
        @"
Set-Content -LiteralPath '$($script:Marker)' -Value 'script' -Encoding utf8
"@ | Set-Content -LiteralPath $script:ScriptPath -Encoding utf8
    }

    BeforeEach { Remove-Item -LiteralPath $script:Marker -Force -ErrorAction SilentlyContinue }

    It 'runs a script from hooks.scripts.<phase>' {
        $cfg = @{ hooks = @{ scripts = @{ preCommit = @($script:ScriptPath) } } }
        $null = Invoke-GSyncHook -HookType 'pre-commit' -Config $cfg
        Get-Content -LiteralPath $script:Marker -Raw | Should -Match 'script'
    }

    It 'runs a command from hooks.commands.<phase>' {
        $cfg = @{ hooks = @{ commands = @{ preCommit = @("Set-Content -LiteralPath '$($script:Marker)' -Value 'command' -Encoding utf8") } } }
        $null = Invoke-GSyncHook -HookType 'pre-commit' -Config $cfg
        Get-Content -LiteralPath $script:Marker -Raw | Should -Match 'command'
    }

    It 'does not run a script registered for a different phase' {
        $cfg = @{ hooks = @{ scripts = @{ prePush = @($script:ScriptPath) } } }
        $null = Invoke-GSyncHook -HookType 'pre-commit' -Config $cfg
        Test-Path -LiteralPath $script:Marker | Should -BeFalse
    }
}