#Run Pester test suite for _Sync (uses Pester 5.7.1 from local profile)
$TestRoot = 'C:\Users\dvlproeng-02\Desktop\TRUNG SON\backup\_Sync\Tests'
$TestFiles = @(Get-ChildItem -Path $TestRoot -Filter '*.Tests.ps1' -ErrorAction SilentlyContinue) | Where-Object { $_.Name -notmatch 'DocsDrift' }

if ($TestFiles.Count -eq 0) {
    Write-Host "No test files found" -ForegroundColor Yellow
} else {
    Write-Host "Running $($TestFiles.Count) test files..."
    Import-Module Pester -Version 5.7.1 -Force
    Invoke-Pester -Path $TestFiles.FullName -Output Detailed -EnableExit
}
