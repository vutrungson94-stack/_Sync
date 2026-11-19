#Requires -Version 5.1
Set-StrictMode -Version 1.0
# PHP language plugin (thin wrapper over LanguagePlugin.Base.ps1)
#
# Composer is the manifest (JSON), so the manifest reader parses it; the
# commands are the conventional ones and the preflight warning keeps the
# missing-toolchain case visible instead of pretending the build passed.

$script:PluginName = 'Php'
$script:SupportedLanguages = @('php')
$script:PluginDescription = 'PHP build/test/lint scaffold for multi-language gsync support'
$script:ManifestFile = 'composer.json'
$script:ManifestIsJson = $true
$script:PreflightWarning = 'php plugin preflight: php and composer required'
$script:BuildCommand = 'composer install --no-interaction --no-progress'
$script:TestCommand = 'composer test'
$script:LintCommand = 'composer lint'

. (Join-Path $PSScriptRoot 'LanguagePlugin.Base.ps1')