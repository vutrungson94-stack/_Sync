#Run Pester test suite for _Sync
Import-Module (Join-Path $PSScriptRoot 'Modules/Locale.psm1') -Force -DisableNameChecking
$testFiles = Get-ChildItem -Path (Join-Path $PSScriptRoot 'Tests') -Filter '*.Tests.ps1' -ErrorAction SilentlyContinue
$testFiles = @($testFiles | Where-Object { $_.Name -notmatch 'DocsDrift' })
if ($testFiles.Count -eq 0) { Write-Host (Get-LocaleMessage -Key 'gsync.msg.tests.noneFound') }
& "$PSScriptRoot\_modules\pester\*\bin\Pester.ps1" -Path $testFiles.FullName 2>&1 | Out-File -FilePath $env:TEMP\_pester_output.txt
Get-Content $env:TEMP\_pester_output.txt