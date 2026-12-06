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
    foreach ($pkg in @($doc.coverage.packages.package)) {
        foreach ($cls in @($pkg.classes.class)) {
            $fileName = if ($cls.filename) { [string]$cls.filename } elseif ($cls.name) { [string]$cls.name } else { 'unknown' }
            foreach ($ln in @($cls.lines.line)) {
                $key = "$fileName|$([string]$ln.number)"
                $hits = 0
                if ($null -ne $ln.hits) { [void][int]::TryParse([string]$ln.hits, [ref]$hits) }
                if (-not $lineMap.ContainsKey($key) -or $hits -gt $lineMap[$key]) { $lineMap[$key] = $hits }
            }
        }
    }
}

$total = $lineMap.Count
$covered = 0
foreach ($v in $lineMap.Values) { if ($v -gt 0) { $covered++ } }
$rate = if ($total -gt 0) { [math]::Round($covered / $total, 4) } else { 0 }
$percent = [math]::Round($rate * 100, 2)

$xml = New-Object System.Xml.XmlDocument
$cov = $xml.AppendChild($xml.CreateElement('coverage'))
$cov.SetAttribute('version', '1.0')
$cov.SetAttribute('timestamp', (Get-Date).ToString('o'))
$cov.SetAttribute('lines-valid', [string]$total)
$cov.SetAttribute('lines-covered', [string]$covered)
$cov.SetAttribute('line-rate', [string]$rate)
$packages = $cov.AppendChild($xml.CreateElement('packages'))

$grouped = @($lineMap.Keys | ForEach-Object {
        $parts = [string]$_ -split '\|', 2
        [pscustomobject]@{ File = $parts[0]; Number = $parts[1]; Hits = $lineMap[$_] }
    } | Group-Object -Property File)

foreach ($group in $grouped) {
    $pkg = $packages.AppendChild($xml.CreateElement('package'))
    $pkg.SetAttribute('name', [string]$group.Name)
    $classes = $pkg.AppendChild($xml.CreateElement('classes'))
    $cls = $classes.AppendChild($xml.CreateElement('class'))
    $cls.SetAttribute('name', [string]$group.Name)
    $cls.SetAttribute('filename', [string]$group.Name)
    $lines = $cls.AppendChild($xml.CreateElement('lines'))
    foreach ($entry in @($group.Group | Sort-Object { [int]$_.Number })) {
        $line = $lines.AppendChild($xml.CreateElement('line'))
        $line.SetAttribute('number', [string]$entry.Number)
        $line.SetAttribute('hits', [string]$entry.Hits)
    }
}

$xml.Save($OutputPath)
Write-Host ("merged {0} coverage file(s): {1}% ({2}/{3} lines) -> {4}" -f $files.Count, $percent, $covered, $total, $OutputPath)
if ($Floor -gt 0 -and $percent -lt $Floor) {
    Write-Error ("coverage {0}% is below floor {1}%" -f $percent, $Floor)
    exit 1
}
exit 0