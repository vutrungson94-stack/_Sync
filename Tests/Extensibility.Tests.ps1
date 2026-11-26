#Requires -Version 5.1
#Requires -Module Pester

# Extensibility.Tests.ps1 — plugin paths and Steps are real contracts, not
# directories that happen to ship. A fixture plugin/step must actually run.

$bootstrapPath = Join-Path $PSScriptRoot '_TestBootstrap.ps1'
if (Test-Path $bootstrapPath) { . $bootstrapPath }
Set-StrictMode -Version 1.0

Describe 'External plugin roots' {
    BeforeAll {
        $script:Root = (Resolve-Path (Split-Path -Parent $PSScriptRoot)).Path
        Import-Module (Join-Path $script:Root 'Modules/PluginRegistry.psm1') -Force -DisableNameChecking -ErrorAction Stop
        $script:External = Join-Path $TestDrive 'external-plugins'
        New-Item -ItemType Directory -Path $script:External -Force | Out-Null
        $pluginPath = Join-Path $script:External 'ExternalDemo.psm1'
        @'
function ExternalDemo-GetPluginInfo { [pscustomobject]@{ Name='ExternalDemo'; Version='1.0.0' } }
function ExternalDemo-InvokePluginValidate { return $true }
function ExternalDemo-InvokePluginSync { param([string]$WorkingDir) 'external-sync-ran' }
function Get-PluginInfo { ExternalDemo-GetPluginInfo }
function InvokePluginValidate { ExternalDemo-InvokePluginValidate }
function InvokePluginSync { param([string]$WorkingDir) ExternalDemo-InvokePluginSync -WorkingDir $WorkingDir }
function InvokePluginBuild { }
function InvokePluginTest { }
function InvokePluginLint { }
Export-ModuleMember -Function @('ExternalDemo-GetPluginInfo','ExternalDemo-InvokePluginValidate','ExternalDemo-InvokePluginSync','Get-PluginInfo','InvokePluginValidate','InvokePluginSync','InvokePluginBuild','InvokePluginTest','InvokePluginLint')
'@ | Set-Content -LiteralPath $pluginPath -Encoding utf8
    }

    It 'registers a plugin from an external root' {
        $registered = @(Register-Plugins -Root @((Join-Path $script:Root 'Plugins'), $script:External))
        $registered.Name | Should -Contain 'ExternalDemo'
    }

    It 'can execute an external plugin command' {
        $null = Register-Plugins -Root @((Join-Path $script:Root 'Plugins'), $script:External)
        $result = Invoke-PluginCommand -PluginName 'ExternalDemo' -CommandName 'InvokePluginSync' -WorkingDir $TestDrive
        $result | Should -Be 'external-sync-ran'
    }

    It 'can isolate a plugin in a child job' {
        $null = Register-Plugins -Root @((Join-Path $script:Root 'Plugins'), $script:External)
        $result = Invoke-PluginCommand -PluginName 'ExternalDemo' -CommandName 'InvokePluginSync' -WorkingDir $TestDrive -Isolation job
        $result | Should -Contain 'external-sync-ran'
    }

    It 'rejects a plugin that declares an incompatible ApiVersion (falsifiability)' {
        $badPath = Join-Path $script:External 'BadVersion.psm1'
        (Get-Content -LiteralPath (Join-Path $script:External 'ExternalDemo.psm1') -Raw) -replace "Version='1.0.0'", "Version='9.9.9'; ApiVersion='99.0'" |
            Set-Content -LiteralPath $badPath -Encoding utf8
        $gate = Invoke-SyncPluginGate -Root $script:External
        $gate.Passed | Should -BeFalse
        $gate.Findings.Detail | Should -Match 'ApiVersion'
        Remove-Item -LiteralPath $badPath -Force
    }
}

Describe 'Steps extension point' {
    BeforeAll {
        $script:Root = (Resolve-Path (Split-Path -Parent $PSScriptRoot)).Path
        Import-Module (Join-Path $script:Root 'Modules/Steps.psm1') -Force -DisableNameChecking -ErrorAction Stop
        $script:StepDir = Join-Path $TestDrive 'steps'
        New-Item -ItemType Directory -Path $script:StepDir -Force | Out-Null
        $script:Marker = Join-Path $TestDrive 'step-ran.txt'
        @(
            "param([hashtable]`$Context)",
            "Set-Content -LiteralPath '$($script:Marker)' -Value (`$Context.Phase + ':' + `$Context.Project) -Encoding utf8"
        ) | Set-Content -LiteralPath (Join-Path $script:StepDir 'GoodStep.ps1') -Encoding utf8
        'Write-Host "no context parameter"' | Set-Content -LiteralPath (Join-Path $script:StepDir 'BadStep.ps1') -Encoding utf8
        $script:Config = @{
            steps = @{
                enabled = $true
                paths   = @((Join-Path $script:StepDir 'GoodStep.ps1'), (Join-Path $script:StepDir 'BadStep.ps1'))
                phase   = 'post-sync'
            }
        }
    }

    It 'runs only steps that honour the [hashtable]$Context contract' {
        $steps = @(Get-SyncSteps -Config $script:Config -Phase 'post-sync' -Root $TestDrive)
        $steps.Count | Should -Be 1
        $steps[0].Name | Should -Be 'GoodStep'
    }

    It 'executes the step with a real context' {
        $results = @(Invoke-SyncSteps -Config $script:Config -Phase 'post-sync' -Project $TestDrive -Root $TestDrive)
        $results.Count | Should -Be 1
        $results[0].Status | Should -Be 'ok'
        Get-Content -LiteralPath $script:Marker -Raw | Should -Match 'post-sync'
    }

    It 'does not run a step from a different phase' {
        $results = @(Invoke-SyncSteps -Config $script:Config -Phase 'pre-commit' -Project $TestDrive -Root $TestDrive)
        $results.Count | Should -Be 0
    }

    It 'is inert when disabled (falsifiability)' {
        $disabled = @{ steps = @{ enabled = $false; paths = @((Join-Path $script:StepDir 'GoodStep.ps1')); phase = 'post-sync' } }
        @(Get-SyncSteps -Config $disabled -Phase 'post-sync' -Root $TestDrive).Count | Should -Be 0
    }
}

Describe 'Plugin manifest and dependency order' {
    BeforeAll {
        $script:Root = (Resolve-Path (Split-Path -Parent $PSScriptRoot)).Path
        Import-Module (Join-Path $script:Root 'Modules/PluginRegistry.psm1') -Force -DisableNameChecking -ErrorAction Stop
        $script:ManifestDir = Join-Path $TestDrive 'manifest-plugins'
        New-Item -ItemType Directory -Path $script:ManifestDir -Force | Out-Null
        $template = @'
function {0}-GetPluginInfo {{ [pscustomobject]@{{ Name='{0}'; Version='1.0.0'; ApiVersion='1.0'; Provides=@({1}); Requires=@({2}) }} }}
function {0}-InvokePluginValidate {{ return $true }}
function {0}-InvokePluginSync {{ param([string]$WorkingDir) '{0}' }}
function Get-PluginInfo {{ {0}-GetPluginInfo }}
function InvokePluginValidate {{ {0}-InvokePluginValidate }}
function InvokePluginSync {{ param([string]$WorkingDir) {0}-InvokePluginSync -WorkingDir $WorkingDir }}
function InvokePluginBuild {{ }}
function InvokePluginTest {{ }}
function InvokePluginLint {{ }}
Export-ModuleMember -Function @('{0}-GetPluginInfo','{0}-InvokePluginValidate','{0}-InvokePluginSync','Get-PluginInfo','InvokePluginValidate','InvokePluginSync','InvokePluginBuild','InvokePluginTest','InvokePluginLint')
'@
        foreach ($spec in @(
                @{ Name = 'BLogger'; Provides = "'logger'"; Requires = '' },
                @{ Name = 'AStorage'; Provides = "'storage'"; Requires = "'logger'" },
                @{ Name = 'CMissing'; Provides = ''; Requires = "'not-installed'" }
            )) {
            $template -f $spec.Name, $spec.Provides, $spec.Requires |
                Set-Content -LiteralPath (Join-Path $script:ManifestDir "$($spec.Name).psm1") -Encoding utf8
        }
        $null = Register-Plugins -Root @($script:ManifestDir)
    }

    It 'orders a plugin after the capability it requires' {
        $order = Get-SyncPluginExecutionOrder -Plugins @(Get-RegisteredPlugins)
        $names = @($order.Ordered | ForEach-Object { $_.Name })
        $names.IndexOf('BLogger') | Should -BeLessThan $names.IndexOf('AStorage')
        $order.Issues | Should -Match 'not-installed'
    }

    It 'reports a dependency cycle instead of silently running in file order' {
        $cycleDir = Join-Path $TestDrive 'cycle-plugins'
        New-Item -ItemType Directory -Path $cycleDir -Force | Out-Null
        $template -f 'CycleA', "'cap-a'", "'cap-b'" | Set-Content -LiteralPath (Join-Path $cycleDir 'CycleA.psm1') -Encoding utf8
        $template -f 'CycleB', "'cap-b'", "'cap-a'" | Set-Content -LiteralPath (Join-Path $cycleDir 'CycleB.psm1') -Encoding utf8
        $null = Register-Plugins -Root @($cycleDir)
        $order = Get-SyncPluginExecutionOrder -Plugins @(Get-RegisteredPlugins)
        $order.Ordered.Count | Should -Be 0
        $order.Issues | Should -Match 'cycle'
    }

    It 'makes the gate fail on unresolved requirements (falsifiability)' {
        $gate = Invoke-SyncPluginGate -Root $script:ManifestDir
        $gate.Passed | Should -BeFalse
        $gate.Findings.Detail | Should -Match 'not-installed'
    }
}

Describe 'Plugin tool-version constraint (ported from _Build)' {
    BeforeAll {
        $script:Root = (Resolve-Path (Split-Path -Parent $PSScriptRoot)).Path
        Import-Module (Join-Path $script:Root 'Modules/PluginRegistry.psm1') -Force -DisableNameChecking -ErrorAction Stop
    }

    It 'accepts a plugin whose tool window contains the current version' {
        $r = Test-GSyncPluginToolVersion -MinToolVersion '5.0.0' -MaxToolVersion '7.0.0' -ToolVersion '6.0.0'
        $r.Compatible | Should -BeTrue
    }

    It 'rejects a plugin that requires a newer tool (falsifiability)' {
        $r = Test-GSyncPluginToolVersion -MinToolVersion '99.0.0' -ToolVersion '6.0.0'
        $r.Compatible | Should -BeFalse
        $r.Reason | Should -Match '>= 99.0.0'
    }

    It 'rejects a plugin capped below the current tool' {
        $r = Test-GSyncPluginToolVersion -MaxToolVersion '5.0.0' -ToolVersion '6.0.0'
        $r.Compatible | Should -BeFalse
    }

    It 'reads the version from the tool manifest, not a hand-maintained file' {
        Get-GSyncPluginToolVersion | Should -Be '6.0.0'
    }
}
