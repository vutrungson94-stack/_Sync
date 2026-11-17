#Requires -Version 5.1
Set-StrictMode -Version 1.0
# .NET language plugin (thin wrapper over LanguagePlugin.Base.ps1)

$script:PluginName = 'Dotnet'
$script:SupportedLanguages = @('dotnet', 'csharp', 'fsharp', 'vbnet')
$script:PluginDescription = '.NET build/test/lint scaffold for multi-language gsync support'
$script:ManifestFile = '*.csproj'
# A csproj is XML, not JSON: the base must hand back the raw text so the
# presence check still passes and the build is not silently skipped.
$script:ManifestIsJson = $false
$script:PreflightWarning = 'dotnet plugin preflight: dotnet SDK required'
$script:BuildCommand = 'dotnet build --nologo -v minimal'
$script:TestCommand = 'dotnet test --nologo -v minimal'
$script:LintCommand = 'dotnet format --verify-no-changes --verbosity minimal'

. (Join-Path $PSScriptRoot 'LanguagePlugin.Base.ps1')