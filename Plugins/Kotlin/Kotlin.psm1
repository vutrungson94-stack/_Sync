#Requires -Version 5.1
Set-StrictMode -Version 1.0
# Kotlin language plugin (thin wrapper over LanguagePlugin.Base.ps1)
$script:PluginName = 'Kotlin'
$script:SupportedLanguages = @('kotlin', 'kt', 'kts')
$script:PluginDescription = 'Kotlin build/test/lint scaffold for multi-language gsync support'
$script:ManifestFile = 'build.gradle.kts'
$script:PreflightWarning = 'kotlin plugin preflight: kotlinc/gradle required'
$script:BuildCommand = './gradlew build'
$script:TestCommand = './gradlew test'
$script:LintCommand = 'ktlint'
$script:ManifestIsJson = $false
. (Join-Path (Split-Path $PSScriptRoot -Parent) 'LanguagePlugin.Base.ps1')
