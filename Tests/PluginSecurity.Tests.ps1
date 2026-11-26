#Requires -Version 5.1
#Requires -Module Pester

# PluginSecurity.Tests.ps1 — third-party plugins are code execution. A signed
# plugin gate must fail closed, and an external plugin must be isolated.

$bootstrapPath = Join-Path $PSScriptRoot '_TestBootstrap.ps1'
if (Test-Path $bootstrapPath) { . $bootstrapPath }
Set-StrictMode -Version 1.0

Describe 'Plugin signature gate' {
    BeforeAll {
        $script:Root = (Resolve-Path (Split-Path -Parent $PSScriptRoot)).Path
        Import-Module (Join-Path $script:Root 'Modules/PluginRegistry.psm1') -Force -DisableNameChecking -ErrorAction Stop
        Import-Module (Join-Path $script:Root 'Modules/PluginSecurity.psm1') -Force -DisableNameChecking -ErrorAction Stop
        $script:Key = [System.Security.Cryptography.RSA]::Create(2048)
        $script:PublicXml = $script:Key.ToXmlString($false)
        $script:Dir = Join-Path $TestDrive 'signed-plugins'
        New-Item -ItemType Directory -Path $script:Dir -Force | Out-Null
        $script:PluginFile = Join-Path $script:Dir 'SignedDemo.psm1'
        @'
function SignedDemo-GetPluginInfo { [pscustomobject]@{ Name='SignedDemo'; Version='1.0.0'; ApiVersion='1.0' } }
function SignedDemo-InvokePluginValidate { return $true }
function SignedDemo-InvokePluginSync { param([string]$WorkingDir) 'signed' }
function Get-PluginInfo { SignedDemo-GetPluginInfo }
function InvokePluginValidate { SignedDemo-InvokePluginValidate }
function InvokePluginSync { param([string]$WorkingDir) SignedDemo-InvokePluginSync -WorkingDir $WorkingDir }
function InvokePluginBuild { }
function InvokePluginTest { }
function InvokePluginLint { }
Export-ModuleMember -Function @('SignedDemo-GetPluginInfo','SignedDemo-InvokePluginValidate','SignedDemo-InvokePluginSync','Get-PluginInfo','InvokePluginValidate','InvokePluginSync','InvokePluginBuild','InvokePluginTest','InvokePluginLint')
'@ | Set-Content -LiteralPath $script:PluginFile -Encoding utf8
        $script:Signature = $script:Key.SignData(
            [System.IO.File]::ReadAllBytes($script:PluginFile),
            [System.Security.Cryptography.HashAlgorithmName]::SHA256,
            [System.Security.Cryptography.RSASignaturePadding]::Pkcs1)
        [System.IO.File]::WriteAllText((Get-GSyncPluginSignaturePath -ModulePath $script:PluginFile),
            [Convert]::ToBase64String($script:Signature), (New-Object System.Text.UTF8Encoding($false)))
    }

    AfterAll { $script:Key.Dispose() }

    It 'verifies a signed plugin with the configured public key' {
        Test-GSyncPluginSignature -ModulePath $script:PluginFile -PublicKeyXml $script:PublicXml | Should -BeTrue
    }

    It 'rejects a tampered plugin (falsifiability)' {
        $copy = Join-Path $TestDrive 'Tampered.psm1'
        Copy-Item -LiteralPath $script:PluginFile -Destination $copy -Force
        $sigCopy = Get-GSyncPluginSignaturePath -ModulePath $copy
        Copy-Item -LiteralPath (Get-GSyncPluginSignaturePath -ModulePath $script:PluginFile) -Destination $sigCopy -Force
        Add-Content -LiteralPath $copy -Value '# tampered'
        Test-GSyncPluginSignature -ModulePath $copy -PublicKeyXml $script:PublicXml | Should -BeFalse
    }

    It 'fails closed when signatures are required but no key is configured' {
        $result = Test-GSyncPluginSignatures -Plugins @([pscustomobject]@{ Name = 'SignedDemo'; Path = $script:PluginFile }) -RequireSignature
        $result.Passed | Should -BeFalse
        $result.Findings | Should -Match 'no trusted RSA public key'
    }

    It 'passes the gate only with a valid signature' {
        $cfg = @{ plugins = @{ trustedPublicKeys = @($script:PublicXml) } }
        $plugins = @([pscustomobject]@{ Name = 'SignedDemo'; Path = $script:PluginFile })
        (Test-GSyncPluginSignatures -Plugins $plugins -Config $cfg -RequireSignature).Passed | Should -BeTrue
        $gate = Invoke-SyncPluginGate -Root $script:Dir -RequireSignature -TrustedPublicKeys @($script:PublicXml)
        $gate.Passed | Should -BeTrue
    }

    It 'marks plugins loaded outside the tool root as external' {
        $null = Register-Plugins -Root @($script:Dir)
        $external = @(Get-RegisteredPlugins | Where-Object { $_.External })
        $external.Count | Should -Be 1
        $null = Register-Plugins -Root @((Join-Path $script:Root 'Plugins'))
        $shippedExternal = @(Get-RegisteredPlugins | Where-Object { $_.External })
        $shippedExternal.Count | Should -Be 0
    }
}
