#Requires -Version 5.1
Set-StrictMode -Version 1.0
# Ruby language plugin (thin wrapper over LanguagePlugin.Base.ps1)
$script:PluginName = 'Ruby'
$script:SupportedLanguages = @('ruby', 'Gemfile')
$script:PluginDescription = 'Ruby build/test/plugin scaffold for multi-language gsync support'
$script:ManifestFile = 'Gemfile'
$script:PreflightWarning = 'ruby plugin preflight: bundle/rails required'
$script:BuildCommand = 'bundle exec rake build'
$script:TestCommand = 'bundle exec rake test'
$script:LintCommand = 'bundle exec rubocop'
$script:ManifestIsJson = $false
. (Join-Path (Split-Path $PSScriptRoot -Parent) 'LanguagePlugin.Base.ps1')