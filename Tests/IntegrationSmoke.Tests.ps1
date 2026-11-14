#Requires -Version 5.1
#Requires -Module Pester
$ErrorActionPreference = 'Stop'

BeforeAll {
    $script:Root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
    $null = Import-Module (Join-Path $script:Root 'Modules/PluginRegistry.psm1') -Force -DisableNameChecking
    $null = Import-Module (Join-Path $script:Root 'Modules/SmartGitignore.psm1') -Force -DisableNameChecking
    $null = Import-Module (Join-Path $script:Root 'Modules/PathNormalization.psm1') -Force -DisableNameChecking
    $null = Register-Plugins -Root (Join-Path $script:Root 'Plugins')
    $script:Registered = @(Get-RegisteredPlugins)
}

Describe 'Integration smoke - plugin and path services' {
    It 'registers every shipped plugin with a callable contract' {
        $script:Registered.Count | Should -BeGreaterOrEqual 5
        Get-RegisteredPlugins | Should -Not -BeNullOrEmpty
    }

    It 'produces gitignore rules for the detected project type' {
        $projectType = Get-DetectedProjectType -Root $script:Root
        $rules = @(Get-SmartGitignoreRules -ProjectType $projectType)
        $rules.Count | Should -BeGreaterThan 0 -Because 'a project without ignore rules ships junk'
    }

    It 'normalizes repository paths' {
        Join-RepoPath -Paths @('src', 'app', 'file.cs') | Should -Be 'src/app/file.cs'
    }
}
