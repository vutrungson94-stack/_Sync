#Requires -Version 5.1
Set-StrictMode -Version 1.0
# C++ language plugin (thin wrapper over LanguagePlugin.Base.ps1)
$script:PluginName = 'Cpp'
$script:SupportedLanguages = @('cpp', 'cxx', 'cc', 'hpp', 'hxx', 'hh', 'CMakeLists.txt')
$script:PluginDescription = 'C++ build/test/lint scaffold for multi-language gsync support'
$script:ManifestFile = 'CMakeLists.txt'
$script:PreflightWarning = 'cpp plugin preflight: cmake/g++ required'
$script:BuildCommand = 'cmake --build .'
$script:TestCommand = 'ctest --output-on-failure'
$script:LintCommand = 'clang-tidy --checks=*'
$script:ManifestIsJson = $false
. (Join-Path (Split-Path $PSScriptRoot -Parent) 'LanguagePlugin.Base.ps1')
