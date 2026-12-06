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
    $report = $doc.report
    if (-not $report) { continue }
    foreach ($pkg in @($report.package)) {
        foreach ($cls in @($pkg.class)) {
            $className = if ($cls.name) { [string]$cls.name } else { [string]$cls.sourcefilename }
            foreach ($method in @($cls.method)) {
                $line = if ($null -ne $method.line) { [string]$method.line } else { '0' }
                $key = "$className|$line"
                $covered = 0
                $missed = 0
                foreach ($counter in @($method.counter)) {
                    if ([string]$counter.type -eq 'LINE') {
                        [void][int]::TryParse([string]$counter.covered, [ref]$covered)
                        [void][int]::TryParse([string]$counter.missed, [ref]$missed)
                    }
                }
                if (-not $lineMap.ContainsKey($key)) {
                    $lineMap[$key] = [pscustomobject]@{ Class = $className; Line = $line; Covered = $covered; Missed = $missed }
                }
                else {
                    if ($covered -gt $lineMap[$key].Covered) { $lineMap[$key].Covered = $covered }
                    if ($missed -gt $lineMap[$key].Missed) { $lineMap[$key].Missed = $missed }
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
$classes = $packages.AppendChild($xml.CreateElement('class'))
$classes.SetAttribute('name', 'merged')
$classes.SetAttribute('sourcefilename', 'merged')
foreach ($entry in @($lineMap.Values | Sort-Object Class, { [int]$_.Line })) {
    $method = $classes.AppendChild($xml.CreateElement('method'))
    $method.SetAttribute('name', $entry.Class)
    $method.SetAttribute('desc', '()')
    $method.SetAttribute('line', [string]$entry.Line)
    $counter = $method.AppendChild($xml.CreateElement('counter'))
    $counter.SetAttribute('type', 'LINE')
    $counter.SetAttribute('missed', [string]$entry.Missed)
    $counter.SetAttribute('covered', [string]$entry.Covered)
}
$xml.Save($OutputPath)
Write-Host ("merged {0} coverage file(s): {1}% ({2}/{3} lines) -> {4}" -f $files.Count, $percent, $covered, $total, $OutputPath)
if ($Floor -gt 0 -and $percent -lt $Floor) {
    Write-Error ("coverage {0}% is below floor {1}%" -f $percent, $Floor)
    exit 1
}
exit 0