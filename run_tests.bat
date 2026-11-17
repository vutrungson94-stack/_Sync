@echo off
cd /d C:\Users\dvlproeng-02\Desktop\TRUNG SON\backup\_Sync
echo Running tests with Pester 5.7.1...
powershell -NoProfile -ExecutionPolicy Bypass -Command "Import-Module Pester -Version 5.7.1 -Force; Invoke-Pester -Path 'C:\Users\dvlproeng-02\Desktop\TRUNG SON\backup\_Sync\Tests' -Output Detailed -EnableExit -CI"
