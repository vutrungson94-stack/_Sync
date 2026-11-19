#Requires -Version 5.1
Set-StrictMode -Version 1.0
# Rust language plugin (thin wrapper over LanguagePlugin.Base.ps1)
$script:PluginName = 'Rust'
$script:SupportedLanguages = @('rust', 'Cargo.toml')
$script:PluginDescription = 'Rust build/test/lint scaffold for multi-language gsync support'
$script:ManifestFile = 'Cargo.toml'
$script:PreflightWarning = 'rust plugin preflight: cargo/clippy required'
$script:BuildCommand = 'cargo build'
$script:TestCommand = 'cargo test'
$script:LintCommand = 'cargo clippy'
$script:ManifestIsJson = $false
. (Join-Path (Split-Path $PSScriptRoot -Parent) 'LanguagePlugin.Base.ps1')