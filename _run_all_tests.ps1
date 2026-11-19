#Run Pester test suite for _Sync (uses Pester 5.7.1 from local profile)
Import-Module (Join-Path $PSScriptRoot 'Modules/Locale.psm1') -Force -DisableNameChecking
$TestRoot = Join-Path $PSScriptRoot 'Tests'
$TestFiles = @(Get-ChildItem -Path $TestRoot -Filter '*.Tests.ps1' -ErrorAction SilentlyContinue) | Where-Object { $_.Name -notmatch 'DocsDrift' }

if ($TestFiles.Count -eq 0) {
    Write-Host (Get-LocaleMessage -Key 'gsync.msg.tests.noneFound') -ForegroundColor Yellow
} else {
    Write-Host (Get-LocaleMessage -Key 'gsync.msg.tests.running' -MessageArgs @($TestFiles.Count))
    Import-Module Pester -Version 5.7.1 -Force
    Invoke-Pester -Path $TestFiles.FullName -Output Detailed -EnableExit
}