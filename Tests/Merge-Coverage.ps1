#Requires -Version 5.1
param(
    [string]$InputPath = (Get-Location).Path,
    [string]$OutputPath = (Join-Path $InputPath 'coverage.xml'),
    [double]$Floor = 0
)
Set-StrictMode -Version 1.0
$ErrorActionPreference = 'Stop'

$files = @(Get-ChildItem -LiteralPath $InputPath -Filter 'coverage*.xml' -File -ErrorAction SilentlyContinue)
if ($files.Count -eq 0) { Write-Error "No coverage XML files found in $InputPath"; exit 2 }

$lineMap = @{}
foreach ($file in $files) {
    [xml]$doc = Get-Content -LiteralPath $file.FullName -Raw
    if (-not $doc.report) { continue }
    foreach ($pkg in @($doc.report.package)) {
        foreach ($src in @($pkg.sourcefile)) {
            $sourceName = if ($src.name) { [string]$src.name } else { 'unknown' }
            foreach ($ln in @($src.line)) {
                $nr = if ($null -ne $ln.nr) { [string]$ln.nr } else { '0' }
                $key = "$sourceName|$nr"
                $covered = 0
                $missed = 0
                [void][int]::TryParse([string]$ln.ci, [ref]$covered)
                [void][int]::TryParse([string]$ln.mi, [ref]$missed)
                if (-not $lineMap.ContainsKey($key) -or $covered -gt $lineMap[$key].Covered) {
                    $lineMap[$key] = [pscustomobject]@{ Source = $sourceName; Nr = $nr; Covered = $covered; Missed = $missed }
                }
            }
        }
    }
}

$covered = 0
$missed = 0
foreach ($v in $lineMap.Values) { $covered += $v.Covered; $missed += $v.Missed }
$total = $covered + $missed
$percent = if ($total -gt 0) { [math]::Round($covered / $total * 100, 2) } else { 0 }

$xml = New-Object System.Xml.XmlDocument
$report = $xml.AppendChild($xml.CreateElement('report'))
$report.SetAttribute('name', 'Pester merged coverage')
$packages = $report.AppendChild($xml.CreateElement('package'))
$packages.SetAttribute('name', 'merged')
$grouped = @($lineMap.Values | Group-Object -Property Source)
foreach ($group in $grouped) {
    $src = $packages.AppendChild($xml.CreateElement('sourcefile'))
    $src.SetAttribute('name', [string]$group.Name)
    foreach ($entry in @($group.Group | Sort-Object { [int]$_.Nr })) {
        $line = $src.AppendChild($xml.CreateElement('line'))
        $line.SetAttribute('nr', [string]$entry.Nr)
        $line.SetAttribute('mi', [string]$entry.Missed)
        $line.SetAttribute('ci', [string]$entry.Covered)
        $line.SetAttribute('mb', '0')
        $line.SetAttribute('cb', '0')
    }
}
$xml.Save($OutputPath)
Write-Host ("merged {0} coverage file(s): {1}% ({2}/{3} lines) -> {4}" -f $files.Count, $percent, $covered, $total, $OutputPath)
if ($Floor -gt 0 -and $percent -lt $Floor) {
    Write-Error ("coverage {0}% is below floor {1}%" -f $percent, $Floor)
    exit 1
}
exit 0