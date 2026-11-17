#Requires -Version 5.1
#Requires -Module Pester

<#
.SYNOPSIS
    Contract and manifest tests for the flat language plugins.
.DESCRIPTION
    A language plugin is valid only when it exports the Flat contract
    (Get-PluginInfo + Invoke-PluginBuild / -Test / -Lint), per
    Modules/PluginRegistry.psm1. These tests pin that contract for every
    shipped language plugin and pin the manifest rule that decides whether a
    build is actually run: JSON manifests are parsed, non-JSON manifests
    (dotnet *.csproj, go.mod) come back as raw text so the gate is not
    silently skipped as "no manifest".

    No test here starts a real toolchain process: the build/test/lint paths
    under test are the skip paths, which must never touch the filesystem or
    the network.
#>

$bootstrapPath = Join-Path $PSScriptRoot '_TestBootstrap.ps1'
if (Test-Path $bootstrapPath) {
    . $bootstrapPath
}

Set-StrictMode -Version 1.0

Describe 'Language plugins (Flat contract)' {
    BeforeAll {
        $script:PluginRoot = Join-Path (Split-Path $PSScriptRoot -Parent) 'Plugins'
    }

    It 'ships a plugin for every declared language family' {
        $names = @(Get-ChildItem -LiteralPath $script:PluginRoot -Filter '*.psm1' -File -ErrorAction SilentlyContinue | ForEach-Object { $_.BaseName })
        foreach ($expected in @('Node', 'Python', 'Dotnet', 'Go')) {
            $names | Should -Contain $expected -Because "the tool ships a $expected plugin"
        }
    }

    It 'satisfies the Flat contract' -TestCases @(
        @{ Name = 'Node' }
        @{ Name = 'Python' }
        @{ Name = 'Dotnet' }
        @{ Name = 'Go' }
    ) {
        param([string]$Name)
        $path = Join-Path $script:PluginRoot "$Name.psm1"
        Test-Path -LiteralPath $path | Should -BeTrue -Because "$Name plugin must be discoverable"
        $module = Import-Module $path -Force -DisableNameChecking -PassThru -ErrorAction Stop
        try {
            $exported = @($module.ExportedFunctions.Keys)
            Test-SyncPluginContract -Exported $exported | Should -Be 'Flat' -Because "$Name must implement the flat language contract"
        } finally {
            Remove-Module $module -Force -ErrorAction SilentlyContinue
        }
    }

    It 'reports its name, type and languages' -TestCases @(
        @{ Name = 'Dotnet'; Language = 'csharp' }
        @{ Name = 'Go'; Language = 'golang' }
    ) {
        param([string]$Name, [string]$Language)
        $module = Import-Module (Join-Path $script:PluginRoot "$Name.psm1") -Force -DisableNameChecking -PassThru -ErrorAction Stop
        try {
            $info = & $module { Get-PluginInfo }
            $info.Name | Should -Be $Name
            $info.PluginType | Should -Be 'MultiLanguage'
            @($info.SupportedLanguages) | Should -Contain $Language
        } finally {
            Remove-Module $module -Force -ErrorAction SilentlyContinue
        }
    }
}

Describe 'Language plugin manifests' {
    BeforeAll {
        $script:PluginRoot = Join-Path (Split-Path $PSScriptRoot -Parent) 'Plugins'
        $script:FixtureRoot = Join-Path ([System.IO.Path]::GetTempPath()) ('gsync-plugin-' + [guid]::NewGuid().ToString('N'))
        $null = New-Item -ItemType Directory -Path $script:FixtureRoot -Force
    }

    AfterAll {
        if (Test-Path -LiteralPath $script:FixtureRoot) {
            Remove-Item -LiteralPath $script:FixtureRoot -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'parses a JSON manifest for the Node plugin' {
        $module = Import-Module (Join-Path $script:PluginRoot 'Node.psm1') -Force -DisableNameChecking -PassThru -ErrorAction Stop
        try {
            $dir = Join-Path $script:FixtureRoot 'node-json'
            $null = New-Item -ItemType Directory -Path $dir -Force
            Set-Content -LiteralPath (Join-Path $dir 'package.json') -Value '{"name":"fixture-node"}' -Encoding UTF8
            $manifest = & $module { param($p) Get-PluginManifest -ProjectPath $p } $dir
            $manifest | Should -Not -BeNullOrEmpty -Because 'package.json is JSON and must be parsed'
            $manifest.name | Should -Be 'fixture-node'
        } finally {
            Remove-Module $module -Force -ErrorAction SilentlyContinue
        }
    }

    It 'returns raw text for a non-JSON manifest (go.mod)' {
        $module = Import-Module (Join-Path $script:PluginRoot 'Go.psm1') -Force -DisableNameChecking -PassThru -ErrorAction Stop
        try {
            $dir = Join-Path $script:FixtureRoot 'go-module'
            $null = New-Item -ItemType Directory -Path $dir -Force
            Set-Content -LiteralPath (Join-Path $dir 'go.mod') -Value "module fixture/go`n`ngo 1.21" -Encoding UTF8
            $manifest = & $module { param($p) Get-PluginManifest -ProjectPath $p } $dir
            $manifest | Should -Not -BeNullOrEmpty -Because 'a present go.mod must not be reported as a missing manifest'
            $manifest.Name | Should -Be 'go.mod'
            $manifest.Raw | Should -Match 'module fixture/go'
        } finally {
            Remove-Module $module -Force -ErrorAction SilentlyContinue
        }
    }

    It 'resolves a wildcard csproj manifest to the first project' {
        $module = Import-Module (Join-Path $script:PluginRoot 'Dotnet.psm1') -Force -DisableNameChecking -PassThru -ErrorAction Stop
        try {
            $dir = Join-Path $script:FixtureRoot 'dotnet-csproj'
            $null = New-Item -ItemType Directory -Path $dir -Force
            Set-Content -LiteralPath (Join-Path $dir 'A.csproj') -Value '<Project Sdk="Microsoft.NET.Sdk"><PropertyGroup><TargetFramework>net8.0</TargetFramework></PropertyGroup></Project>' -Encoding UTF8
            Set-Content -LiteralPath (Join-Path $dir 'B.csproj') -Value '<Project Sdk="Microsoft.NET.Sdk"></Project>' -Encoding UTF8
            $manifest = & $module { param($p) Get-PluginManifest -ProjectPath $p } $dir
            $manifest | Should -Not -BeNullOrEmpty
            $manifest.Name | Should -Be 'A.csproj'
            $manifest.Raw | Should -Match 'TargetFramework'
        } finally {
            Remove-Module $module -Force -ErrorAction SilentlyContinue
        }
    }

    It 'returns nothing when the project has no manifest' {
        $module = Import-Module (Join-Path $script:PluginRoot 'Go.psm1') -Force -DisableNameChecking -PassThru -ErrorAction Stop
        try {
            $dir = Join-Path $script:FixtureRoot 'go-empty'
            $null = New-Item -ItemType Directory -Path $dir -Force
            $manifest = & $module { param($p) Get-PluginManifest -ProjectPath $p } $dir
            $manifest | Should -BeNullOrEmpty
        } finally {
            Remove-Module $module -Force -ErrorAction SilentlyContinue
        }
    }
}
Describe 'Language plugin skip paths' {
    BeforeAll {
        $script:PluginRoot = Join-Path (Split-Path $PSScriptRoot -Parent) 'Plugins'
        $script:FixtureRoot = Join-Path ([System.IO.Path]::GetTempPath()) ('gsync-plugin-skip-' + [guid]::NewGuid().ToString('N'))
        $null = New-Item -ItemType Directory -Path $script:FixtureRoot -Force
    }

    AfterAll {
        if (Test-Path -LiteralPath $script:FixtureRoot) {
            Remove-Item -LiteralPath $script:FixtureRoot -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'skips the build when the project directory does not exist' {
        $module = Import-Module (Join-Path $script:PluginRoot 'Dotnet.psm1') -Force -DisableNameChecking -PassThru -ErrorAction Stop
        try {
            $missing = Join-Path $script:FixtureRoot 'missing-project'
            $result = & $module { param($p) Invoke-PluginBuild -ProjectPath $p } $missing
            $result.ExitCode | Should -Be 0 -Because 'a plugin must never fail the sync over an absent project'
            $result.Output | Should -Match 'build skipped'
        } finally {
            Remove-Module $module -Force -ErrorAction SilentlyContinue
        }
    }

    It 'skips build, test and lint when no manifest is present' {
        $module = Import-Module (Join-Path $script:PluginRoot 'Go.psm1') -Force -DisableNameChecking -PassThru -ErrorAction Stop
        try {
            $dir = Join-Path $script:FixtureRoot 'go-no-manifest'
            $null = New-Item -ItemType Directory -Path $dir -Force
            $build = & $module { param($p) Invoke-PluginBuild -ProjectPath $p } $dir
            $test = & $module { param($p) Invoke-PluginTest -ProjectPath $p } $dir
            $lint = & $module { param($p) Invoke-PluginLint -ProjectPath $p } $dir
            @($build.ExitCode, $test.ExitCode, $lint.ExitCode) | ForEach-Object { $_ | Should -Be 0 }
            $build.Output | Should -Match 'build skipped'
            $test.Output | Should -Match 'test skipped'
            $lint.Output | Should -Match 'lint skipped'
        } finally {
            Remove-Module $module -Force -ErrorAction SilentlyContinue
        }
    }

    It 'reports the toolchain warning in preflight' {
        $module = Import-Module (Join-Path $script:PluginRoot 'Dotnet.psm1') -Force -DisableNameChecking -PassThru -ErrorAction Stop
        try {
            $dir = Join-Path $script:FixtureRoot 'dotnet-empty'
            $null = New-Item -ItemType Directory -Path $dir -Force
            $preflight = & $module { param($p) Invoke-PluginPreflight -ProjectPath $p } $dir
            $preflight.Ready | Should -BeTrue -Because 'preflight warns instead of blocking'
            @(($preflight.Warnings | ForEach-Object { [string]$_ })) | Should -Not -BeNullOrEmpty
        } finally {
            Remove-Module $module -Force -ErrorAction SilentlyContinue
        }
    }
}

Describe 'Language plugin registration' {
    BeforeAll {
        $script:SyncRoot = Split-Path $PSScriptRoot -Parent
        $null = Import-Module (Join-Path $script:SyncRoot 'Modules/PluginRegistry.psm1') -Force -DisableNameChecking -ErrorAction Stop
    }

    It 'registers Dotnet and Go with a Flat contract' {
        $registered = @(Register-Plugins -Root (Join-Path $script:SyncRoot 'Plugins'))
        $names = @($registered | ForEach-Object { $_.Name })
        $names | Should -Contain 'Dotnet'
        $names | Should -Contain 'Go'
        foreach ($name in @('Dotnet', 'Go')) {
            $entry = $registered | Where-Object { $_.Name -eq $name }
            $entry.Contract | Should -Be 'Flat' -Because "$name is a language plugin"
        }
    }
}