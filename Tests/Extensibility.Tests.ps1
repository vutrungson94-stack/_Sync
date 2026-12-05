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

    It 'exposes the plugin API version for deprecation checks' {
        Get-GSyncPluginApiVersion | Should -Be '1.0'
    }
}

Describe 'Steps Root contract and per-step phase' {
    BeforeAll {
        $script:Root = (Resolve-Path (Split-Path -Parent $PSScriptRoot)).Path
        Import-Module (Join-Path $script:Root 'Modules/Steps.psm1') -Force -DisableNameChecking -ErrorAction Stop
        $script:StepDir = Join-Path $TestDrive 'steps-root'
        New-Item -ItemType Directory -Path $script:StepDir -Force | Out-Null
        $script:Marker = Join-Path $TestDrive 'root-step-ran.txt'
        @(
            "param([Parameter(Mandatory)][string]`$Root, [string]`$ConfigPath = '')",
            "Set-Content -LiteralPath '$($script:Marker)' -Value (`$Root + ':' + `$ConfigPath) -Encoding utf8"
        ) | Set-Content -LiteralPath (Join-Path $script:StepDir 'RootStep.ps1') -Encoding utf8
        $script:Config = @{
            steps = @{
                enabled = $true
                paths   = @(
                    @{ path = (Join-Path $script:StepDir 'RootStep.ps1'); phase = 'pre-sync' },
                    @{ path = (Join-Path $script:StepDir 'RootStep.ps1'); phase = 'post-sync'; failOnError = $true }
                )
            }
        }
    }

    It 'resolves a step that uses the shipped [string]$Root contract' {
        $steps = @(Get-SyncSteps -Config $script:Config -Phase 'pre-sync' -Root $TestDrive)
        $steps.Count | Should -Be 1
        $steps[0].Contract | Should -Be 'Root'
    }

    It 'executes a Root-contract step with Root and ConfigPath' {
        $results = @(Invoke-SyncSteps -Config $script:Config -Phase 'pre-sync' -Project $TestDrive -ConfigPath 'cfg.json' -Root $TestDrive)
        $results[0].Status | Should -Be 'ok'
        Get-Content -LiteralPath $script:Marker -Raw | Should -Match 'cfg.json'
    }

    It 'honours a per-step phase instead of one global phase' {
        @(Get-SyncSteps -Config $script:Config -Phase 'post-sync' -Root $TestDrive).Count | Should -Be 1
        @(Get-SyncSteps -Config $script:Config -Phase 'pre-commit' -Root $TestDrive).Count | Should -Be 0
    }
}

Describe 'plugins.enabled master switch' {
    BeforeAll {
        $script:Root = (Resolve-Path (Split-Path -Parent $PSScriptRoot)).Path
        Import-Module (Join-Path $script:Root 'Modules/PluginRegistry.psm1') -Force -DisableNameChecking -ErrorAction Stop
        Import-Module (Join-Path $script:Root 'gsync.module.psm1') -Force -Global -DisableNameChecking -ErrorAction SilentlyContinue
        $script:External = Join-Path $TestDrive 'enabled-plugins'
        New-Item -ItemType Directory -Path $script:External -Force | Out-Null
        @'
function EnabledDemo-GetPluginInfo { [pscustomobject]@{ Name='EnabledDemo'; Version='1.0.0'; ApiVersion='1.0' } }
function Get-PluginInfo { EnabledDemo-GetPluginInfo }
function Invoke-PluginValidate { return $true }
function InvokePluginSync { param([string]$WorkingDir) 'ran' }
function Invoke-PluginBuild { }
function Invoke-PluginTest { }
function Invoke-PluginLint { }
Export-ModuleMember -Function @('EnabledDemo-GetPluginInfo','Get-PluginInfo','Invoke-PluginValidate','InvokePluginSync','Invoke-PluginBuild','Invoke-PluginTest','Invoke-PluginLint')
'@ | Set-Content -LiteralPath (Join-Path $script:External 'EnabledDemo.psm1') -Encoding utf8
    }

    It 'does not register or run plugins when plugins.enabled=false' {
        Clear-RegisteredPlugins
        $cfg = @{ plugins = @{ enabled = $false; pluginPaths = @($script:External) } }
        $null = Invoke-EnabledSyncPlugins -Config $cfg -WorkingDir $TestDrive
        @(Get-RegisteredPlugins).Count | Should -Be 0
    }

    It 'registers plugins when plugins.enabled is absent or true' {
        Clear-RegisteredPlugins
        $cfg = @{ plugins = @{ pluginPaths = @($script:External) } }
        $null = Invoke-EnabledSyncPlugins -Config $cfg -WorkingDir $TestDrive
        @(Get-RegisteredPlugins).Name | Should -Contain 'EnabledDemo'
    }
}

Describe 'Language plugin opt-in execution' {
    BeforeAll {
        $script:Root = (Resolve-Path (Split-Path -Parent $PSScriptRoot)).Path
        Import-Module (Join-Path $script:Root 'Modules/PluginRegistry.psm1') -Force -DisableNameChecking -ErrorAction Stop
        Import-Module (Join-Path $script:Root 'gsync.module.psm1') -Force -Global -DisableNameChecking -ErrorAction SilentlyContinue
        $script:LangDir = Join-Path $TestDrive 'lang-plugins'
        New-Item -ItemType Directory -Path $script:LangDir -Force | Out-Null
        $script:Marker = Join-Path $TestDrive 'lang-built.txt'
        @"
function LangFixture-GetPluginInfo { [pscustomobject]@{ Name='LangFixture'; Version='1.0.0'; ApiVersion='1.0' } }
function Get-PluginInfo { LangFixture-GetPluginInfo }
function Invoke-PluginBuild { param([object]`$ProjectPath) Set-Content -LiteralPath '$($script:Marker)' -Value 'built' -Encoding utf8; @{ ExitCode = 0; Output = 'built' } }
function Invoke-PluginTest { param([object]`$ProjectPath) @{ ExitCode = 0; Output = 'tested' } }
function Invoke-PluginLint { param([object]`$ProjectPath) @{ ExitCode = 0; Output = 'linted' } }
function Invoke-PluginPreflight { param([object]`$ProjectPath) @{ Ready = `$true; Warnings = @(); Errors = @() } }
Export-ModuleMember -Function @('LangFixture-GetPluginInfo','Get-PluginInfo','Invoke-PluginBuild','Invoke-PluginTest','Invoke-PluginLint','Invoke-PluginPreflight')
"@ | Set-Content -LiteralPath (Join-Path $script:LangDir 'LangFixture.psm1') -Encoding utf8
    }

    It 'runs build/test/lint only when plugins.executeLanguagePlugins=true' {
        Clear-RegisteredPlugins
        Remove-Item -LiteralPath $script:Marker -Force -ErrorAction SilentlyContinue
        $cfg = @{ plugins = @{ enabled = $true; executeLanguagePlugins = $true; pluginPaths = @($script:LangDir) } }
        $null = Invoke-EnabledSyncPlugins -Config $cfg -WorkingDir $TestDrive
        Test-Path -LiteralPath $script:Marker | Should -BeTrue
    }

    It 'leaves language plugins validation-only by default' {
        Clear-RegisteredPlugins
        Remove-Item -LiteralPath $script:Marker -Force -ErrorAction SilentlyContinue
        $cfg = @{ plugins = @{ enabled = $true; pluginPaths = @($script:LangDir) } }
        $null = Invoke-EnabledSyncPlugins -Config $cfg -WorkingDir $TestDrive
        Test-Path -LiteralPath $script:Marker | Should -BeFalse
    }
}

Describe 'Deploy target registry' {
    BeforeAll {
        $script:Root = (Resolve-Path (Split-Path -Parent $PSScriptRoot)).Path
        Import-Module (Join-Path $script:Root 'Modules/DeployTargets.psm1') -Force -DisableNameChecking -ErrorAction Stop
        $script:DeployDir = Join-Path $TestDrive 'deploy-types'
        New-Item -ItemType Directory -Path $script:DeployDir -Force | Out-Null
        @'
function Invoke-DeployTarget {
    param($Target, $Config)
    @{ ExitCode = 0; Output = 'fixture-target-ran' }
}
Export-ModuleMember -Function @('Invoke-DeployTarget')
'@ | Set-Content -LiteralPath (Join-Path $script:DeployDir 'DeployTargets.FixtureTarget.psm1') -Encoding utf8
    }

    It 'discovers an external DeployTargets.<Type>.psm1 module' {
        Import-DeployTargetTypes -Root $script:DeployDir
        Get-DeployTargetTypes | Should -Contain 'fixturetarget'
    }

    It 'executes a registered external target type' {
        Import-DeployTargetTypes -Root $script:DeployDir
        $cfg = @{ deploy = @{ enabled = $true; targets = @(@{ name = 'fixture'; type = 'fixturetarget' }) } }
        $r = @(Invoke-SyncDeployTargets -Config $cfg -PassThru)
        $r[0].Output | Should -Match 'fixture-target-ran'
    }

    It 'loads external target modules from deploy.targetPaths' {
        $cfg = @{ deploy = @{ enabled = $true; targetPaths = @($script:DeployDir); targets = @(@{ name = 'fixture'; type = 'fixturetarget' }) } }
        $r = @(Invoke-SyncDeployTargets -Config $cfg -PassThru)
        $r[0].Output | Should -Match 'fixture-target-ran'
    }
}

Describe 'Dynamic pipeline phases and content-gate registry' {
    BeforeAll {
        $script:Root = (Resolve-Path (Split-Path -Parent $PSScriptRoot)).Path
        Import-Module (Join-Path $script:Root 'Core/SyncPipeline.psm1') -Force -DisableNameChecking -ErrorAction Stop
        Import-Module (Join-Path $script:Root 'Modules/ContentGate.psm1') -Force -DisableNameChecking -ErrorAction Stop
        $script:GateDir = Join-Path $TestDrive 'content-gates'
        New-Item -ItemType Directory -Path $script:GateDir -Force | Out-Null
        @'
function Invoke-ContentGateType {
    param($GateType, $Files, $Config)
    $offenders = @([pscustomobject]@{ Path = 'fixture.txt'; Reason = 'fixture-gate-fired'; Line = 0 })
    [pscustomobject]@{ Gate = $GateType; Offenders = $offenders; Count = 1 }
}
Export-ModuleMember -Function @('Invoke-ContentGateType')
'@ | Set-Content -LiteralPath (Join-Path $script:GateDir 'ContentGates.FixtureGate.psm1') -Encoding utf8
        $script:Marker = Join-Path $TestDrive 'custom-phase.txt'
    }

    It 'registers and invokes a custom pipeline phase outside the built-in set' {
        Clear-SyncPipelineHandlers
        Register-SyncPipelineHandler -Phase 'pre-deploy' -Name 'custom' -Handler { param($Context) Set-Content -LiteralPath $script:Marker -Value 'ran' -Encoding utf8 }
        Get-SyncPipelinePhases | Should -Contain 'pre-deploy'
        @(Invoke-SyncPipelinePhase -Phase 'pre-deploy' -Context @{}).Count | Should -Be 1
        Test-Path -LiteralPath $script:Marker | Should -BeTrue
    }

    It 'runs an external content-gate module from contentGate.gatePaths' {
        $file = Join-Path $TestDrive 'fixture.txt'
        Set-Content -LiteralPath $file -Value 'x' -Encoding utf8
        $cfg = @{ contentGate = @{ gateTypes = @('fixturegate'); gatePaths = @($script:GateDir); textExtensions = @('.txt') } }
        $r = Invoke-ContentGate -Files @($file) -GateTypes @('fixturegate') -Config $cfg
        $r.TotalFindings | Should -Be 1
        $r.Findings[0].Gate | Should -Be 'fixturegate'
    }
}
