#Requires -Version 5.1
Set-StrictMode -Version 1.0
# C# language plugin (thin wrapper over LanguagePlugin.Base.ps1)
$script:PluginName = 'Csharp'
$script:SupportedLanguages = @('csharp', 'cs', 'csproj')
$script:PluginDescription = 'C# build/test/lint scaffold for multi-language gsync support'
$script:ManifestFile = '*.csproj'
$script:PreflightWarning = 'csharp plugin preflight: dotnet required'
$script:BuildCommand = 'dotnet build'
$script:TestCommand = 'dotnet test'
$script:LintCommand = 'dotnet format --verify-no-changes'
$script:ManifestIsJson = $false
. (Join-Path (Split-Path $PSScriptRoot -Parent) 'LanguagePlugin.Base.ps1')
