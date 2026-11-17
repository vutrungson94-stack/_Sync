#Requires -Version 5.1
Set-StrictMode -Version 1.0
# Go language plugin (thin wrapper over LanguagePlugin.Base.ps1)

$script:PluginName = 'Go'
$script:SupportedLanguages = @('go', 'golang', 'gomod')
$script:PluginDescription = 'Go build/test/lint scaffold for multi-language gsync support'
$script:ManifestFile = 'go.mod'
# go.mod is plain text, not JSON.
$script:ManifestIsJson = $false
$script:PreflightWarning = 'go plugin preflight: go toolchain required'
$script:BuildCommand = 'go build ./...'
$script:TestCommand = 'go test ./...'
$script:LintCommand = 'go vet ./...'

. (Join-Path $PSScriptRoot 'LanguagePlugin.Base.ps1')