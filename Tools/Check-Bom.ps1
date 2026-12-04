#Requires -Version 5.1
<#
.SYNOPSIS
    Checks UTF-8 BOM on shipped PowerShell scripts.
.DESCRIPTION
    PS 5.1 decodes BOM-less UTF-8 as ANSI, which can corrupt non-ASCII
    bytes and break parsing. Entry scripts, modules, and hooks that contain
    non-ASCII bytes MUST have a UTF-8 BOM. Test/config files with non-ASCII
    are warned (BOM optional). ASCII-only files with BOM are warned (strip).
#>
[CmdletBinding()]
param(
    [string]$Root = (Split-Path -Parent $PSScriptRoot)
)

$entryPatterns = @(
    'gsync.ps1', 'gsync.module.psm1', 'Run-Tests.ps1',
    'Core\*.psm1', 'Modules\*.psm1', 'Enterprise\*\*.psm1',
    'Plugins\*.psm1', 'Steps\*.psm1', 'gsync-*.ps1'
)

$violations = New-Object System.Collections.Generic.List[string]
$warnings  = New-Object System.Collections.Generic.List[string]

Get-ChildItem -LiteralPath $Root -Recurse -Include *.ps1, *.psm1 -File |
    Where-Object { $_.FullName -notmatch '\\\.git\\|\\TestResults\\|\\logs\\|\\build-reports\\|\\\.sync_snapshots' } |
    ForEach-Object {
        $bytes   = [System.IO.File]::ReadAllBytes($_.FullName)
        $hasBom  = ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF)
        $nonAscii = @($bytes | Where-Object { $_ -gt 127 })
        $rel     = $_.FullName.Substring((Get-Item -LiteralPath $Root).FullName.Length + 1)

        if ($nonAscii.Count -gt 0 -and -not $hasBom) {
            $isEntry = $false
            foreach ($pat in $entryPatterns) {
                if ($rel -like $pat) { $isEntry = $true; break }
            }
            if ($isEntry) {
                $violations.Add("MISSING BOM (entry/module/hook): $rel")
            } else {
                $warnings.Add("non-ASCII no BOM (test/config, OK): $rel")
            }
        }
        elseif ($nonAscii.Count -eq 0 -and $hasBom) {
            $warnings.Add("ASCII-only with BOM (consider strip): $rel")
        }
    }

if ($warnings.Count -gt 0) {
    Write-Host "BOM warnings ($($warnings.Count)):" -ForegroundColor Yellow
    $warnings | ForEach-Object { Write-Host "  [warn] $_" }
}
if ($violations.Count -gt 0) {
    Write-Host "BOM violations ($($violations.Count)):" -ForegroundColor Red
    $violations | ForEach-Object { Write-Host "  [FAIL] $_" }
    exit 1
}
Write-Host "BOM check OK (entry scripts have BOM, no violations)." -ForegroundColor Green
exit 0