#Requires -Version 5.1
Set-StrictMode -Version 1.0
# Java language plugin (thin wrapper over LanguagePlugin.Base.ps1)
$script:PluginName = 'Java'
$script:SupportedLanguages = @('java', 'build.gradle', 'pom.xml')
$script:PluginDescription = 'Java build/test/plugin scaffold for multi-language gsync support'
$script:ManifestFile = 'build.gradle'
$script:PreflightWarning = 'java plugin preflight: gradle/javac required'
$script:BuildCommand = 'gradle build'
$script:TestCommand = 'gradle test'
$script:LintCommand = 'gradle lint'
$script:ManifestIsJson = $false
. (Join-Path (Split-Path $PSScriptRoot -Parent) 'LanguagePlugin.Base.ps1')