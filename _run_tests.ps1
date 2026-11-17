#Run Pester test suite for _Sync
$testFiles = Get-ChildItem -Path 'C:\Users\dvlproeng-02\Desktop\TRUNG SON\backup\_Sync\Tests' -Filter '*.Tests.ps1' -ErrorAction SilentlyContinue
$testFiles = @($testFiles | Where-Object { $_.Name -notmatch 'DocsDrift' })
if ($testFiles.Count -eq 0) { Write-Host "No test files found" }
& "$PSScriptRoot\_modules\pester\*\bin\Pester.ps1" -Path $testFiles.FullName 2>&1 | Out-File -FilePath $env:TEMP\_pester_output.txt
Get-Content $env:TEMP\_pester_output.txt
