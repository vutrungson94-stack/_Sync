#Requires -Version 5.1
Set-StrictMode -Version 1.0

$script:ContentGateBuiltIns = @('licenseHeader', 'schemaOrg', 'priceValidation', 'securityHeaders', 'performanceHeaders', 'accessibilityHeaders')
$script:ContentGateRegistry = @{}

function Register-ContentGateType {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory)][string]$ModulePath
    )
    $script:ContentGateRegistry[[string]$Name] = $ModulePath
}

function Get-ContentGateTypes {
    [CmdletBinding()]
    [OutputType([string[]])]
    param()
    $types = @($script:ContentGateBuiltIns)
    foreach ($key in @($script:ContentGateRegistry.Keys)) { $types += [string]$key }
    return @($types | Select-Object -Unique)
}

function Import-ContentGateTypes {
    [CmdletBinding()]
    param([string[]]$Roots = @((Join-Path (Split-Path -Parent $PSScriptRoot) 'Modules')))
    foreach ($root in @($Roots)) {
        if (-not (Test-Path -LiteralPath $root -PathType Container)) { continue }
        foreach ($f in @(Get-ChildItem -LiteralPath $root -Filter 'ContentGates.*.psm1' -File -ErrorAction SilentlyContinue)) {
            $type = [System.IO.Path]::GetFileNameWithoutExtension($f.Name) -replace '^ContentGates\.', ''
            if ($type) { Register-ContentGateType -Name $type -ModulePath $f.FullName }
        }
    }
}

function ConvertTo-GSyncFileInfos {
    [CmdletBinding()]
    [OutputType([System.IO.FileInfo[]])]
    param([object[]]$Files)
    return @($Files | ForEach-Object {
            if ($_ -is [System.IO.FileInfo]) { $_ }
            else { Get-Item -LiteralPath ([string]$_) -ErrorAction SilentlyContinue }
        } | Where-Object { $null -ne $_ })
}

# ContentGate.psm1 - Content validation gates for files before sync/push.
#
# Each gate type inspects a subset of files and reports violations.
# Gates are opt-in per type via gsync.config.json contentGate.gateTypes.

function Test-ContentGateLicenseHeader {
    <#
    .SYNOPSIS
        Checks that source files carry a license header comment.
    .DESCRIPTION
        Scans files with text extensions for a license header block
        (Copyright / SPDX-License-Identifier / MIT / Apache-2.0 / GPL).
        Files without a recognized header are reported as offenders.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][object[]]$Files,
        [string[]]$Extensions = @('.ps1','.psm1','.js','.ts','.py','.java','.cpp','.hpp','.cs','.go','.rs'),
        [string]$HeaderPattern = 'Copyright|SPDX-License-Identifier|MIT License|Apache License|GNU General Public'
    )
    $Files = @(ConvertTo-GSyncFileInfos -Files $Files)
    $offenders = @()
    foreach ($f in $files) {
        if ($f.Extension -notin $Extensions) { continue }
        $content = Get-Content -LiteralPath $f.FullName -Raw -ErrorAction SilentlyContinue
        if (-not $content) { continue }
        if ($content -notmatch $HeaderPattern) {
            $offenders += [PSCustomObject]@{ File = $f.Name; Path = $f.FullName; Reason = (Get-LocaleMessage -Key 'gsync.msg.contentGate.licenseHeaderMissing' -MessageArgs @($f.Name)) }
        }
    }
    return [PSCustomObject]@{ Gate = 'licenseHeader'; Offenders = @($offenders); Count = $offenders.Count }
}

function Test-ContentGateSchemaOrg {
    <#
    .SYNOPSIS
        Validates schema.org structured data (JSON-LD) in HTML/JSON files.
    .DESCRIPTION
        Scans HTML and JSON files for schema.org structured data (JSON-LD script tags
        or @context/@type in JSON). Reports files missing @context or @type.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][object[]]$Files,
        [string[]]$Extensions = @('.html','.htm','.json','.jsonld')
    )
    $Files = @(ConvertTo-GSyncFileInfos -Files $Files)
    $offenders = @()
    foreach ($f in $files) {
        if ($f.Extension -notin $Extensions) { continue }
        $content = Get-Content -LiteralPath $f.FullName -Raw -ErrorAction SilentlyContinue
        if (-not $content) { continue }
        if ($f.Extension -in @('.html','.htm')) {
            $jsonLdPattern = "<script[^>]*type=[`"']application/ld\+json[`"'][^>]*>(.*?)</script>"
            $match = [regex]::Match($content, $jsonLdPattern)
            if ($match.Success) {
                $jsonLd = $match.Groups[1].Value
                if ($jsonLd -notmatch '@context' -or $jsonLd -notmatch '@type') {
                    $offenders += [PSCustomObject]@{ File = $f.Name; Path = $f.FullName; Reason = (Get-LocaleMessage -Key 'gsync.msg.contentGate.schemaOrgInvalid' -MessageArgs @($f.Name)) }
                }
            }
        }
        elseif ($f.Extension -in @('.json','.jsonld')) {
            try {
                $obj = $content | ConvertFrom-Json -ErrorAction Stop
                if (-not $obj.'@context' -or -not $obj.'@type') {
                    $offenders += [PSCustomObject]@{ File = $f.Name; Path = $f.FullName; Reason = (Get-LocaleMessage -Key 'gsync.msg.contentGate.schemaOrgInvalid' -MessageArgs @($f.Name)) }
                }
            } catch {
                $offenders += [PSCustomObject]@{ File = $f.Name; Path = $f.FullName; Reason = (Get-LocaleMessage -Key 'gsync.msg.contentGate.schemaOrgInvalid' -MessageArgs @($f.Name)) }
            }
        }
    }
    return [PSCustomObject]@{ Gate = 'schemaOrg'; Offenders = @($offenders); Count = $offenders.Count }
}

function Test-ContentGatePriceValidation {
    <#
    .SYNOPSIS
        Validates price fields in product data (JSON/JSON-LD/schema.org).
    .DESCRIPTION
        Scans JSON, JSON-LD, and schema.org Product data for valid price fields.
        Requires price to be a positive number.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][object[]]$Files,
        [string[]]$Extensions = @('.json','.jsonld','.html','.htm')
    )
    $Files = @(ConvertTo-GSyncFileInfos -Files $Files)
    $offenders = @()
    foreach ($f in $files) {
        if ($f.Extension -notin $Extensions) { continue }
        $content = Get-Content -LiteralPath $f.FullName -Raw -ErrorAction SilentlyContinue
        if (-not $content) { continue }
        $hasProductType = $false
        $priceFound = $false
        $priceValid = $false
        $productTypePattern = "@type\s*[:=]\s*[`"']Product[`"']"
        $match = [regex]::Match($content, $productTypePattern)
        if ($match.Success) {
            $hasProductType = $true
            $pricePattern = '"price"\s*:\s*([0-9]+\.?[0-9]*)'
            $priceMatch = [regex]::Match($content, $pricePattern)
            if ($priceMatch.Success) {
                $priceFound = $true
                $price = [double]$priceMatch.Groups[1].Value
                if ($price -gt 0) { $priceValid = $true }
            }
        }
        $jsonProductPattern = "@type\s*:\s*[`"']Product[`"']"
        $match2 = [regex]::Match($content, $jsonProductPattern)
        if ($match2.Success) {
            $hasProductType = $true
            $pricePattern = '"price"\s*:\s*([0-9]+\.?[0-9]*)'
            $priceMatch2 = [regex]::Match($content, $pricePattern)
            if ($priceMatch2.Success) {
                $priceFound = $true
                $price = [double]$priceMatch2.Groups[1].Value
                if ($price -gt 0) { $priceValid = $true }
            }
        }
        if ($hasProductType -and -not $priceFound) {
            $offenders += [PSCustomObject]@{ File = $f.Name; Path = $f.FullName; Reason = (Get-LocaleMessage -Key 'gsync.msg.contentGate.priceMissing' -MessageArgs @($f.Name)) }
        }
        elseif ($hasProductType -and -not $priceValid) {
            $offenders += [PSCustomObject]@{ File = $f.Name; Path = $f.FullName; Reason = (Get-LocaleMessage -Key 'gsync.msg.contentGate.priceInvalid' -MessageArgs @($f.Name)) }
        }
    }
    return [PSCustomObject]@{ Gate = 'priceValidation'; Offenders = @($offenders); Count = $offenders.Count }
}

function Test-ContentGateSecurityHeaders {
    <#
    .SYNOPSIS
        Validates HTTP security headers in HTML/JS/TS/JSON config files.
    .DESCRIPTION
        Scans files for security headers best practices (CSP, HSTS, X-Frame-Options, etc.)
        Reports missing or weak security headers in web-facing files.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][object[]]$Files,
        [string[]]$Extensions = @('.html','.htm','.js','.ts','.json','.webmanifest')
    )
    $Files = @(ConvertTo-GSyncFileInfos -Files $Files)
    $offenders = @()
    $requiredHeaders = @(
        @{ Name = 'Content-Security-Policy'; Pattern = 'Content-Security-Policy|CSP' },
        @{ Name = 'X-Frame-Options'; Pattern = 'X-Frame-Options' },
        @{ Name = 'X-Content-Type-Options'; Pattern = 'X-Content-Type-Options' },
        @{ Name = 'Strict-Transport-Security'; Pattern = 'Strict-Transport-Security|HSTS' }
    )
    foreach ($f in $files) {
        if ($f.Extension -notin $Extensions) { continue }
        $content = Get-Content -LiteralPath $f.FullName -Raw -ErrorAction SilentlyContinue
        if (-not $content) { continue }
        $missing = @()
        foreach ($h in $requiredHeaders) {
            if ($content -notmatch $h.Pattern) {
                $missing += $h.Name
            }
        }
        if ($missing.Count -gt 0) {
            $offenders += [PSCustomObject]@{ File = $f.Name; Path = $f.FullName; Reason = (Get-LocaleMessage -Key 'gsync.msg.contentGate.securityHeadersMissing' -MessageArgs @($f.Name, ($missing -join ', '))) }
        }
    }
    return [PSCustomObject]@{ Gate = 'securityHeaders'; Offenders = @($offenders); Count = $offenders.Count }
}

function Test-ContentGatePerformanceHeaders {
    <#
    .SYNOPSIS
        Validates performance headers in HTML/JS/TS/JSON config files.
    .DESCRIPTION
        Scans files for performance-related headers (Timing-Allow-Origin, Server-Timing, etc.)
        Reports missing performance headers in web-facing files.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][object[]]$Files,
        [string[]]$Extensions = @('.html','.htm','.js','.ts','.json','.webmanifest')
    )
    $Files = @(ConvertTo-GSyncFileInfos -Files $Files)
    $offenders = @()
    $requiredHeaders = @(
        @{ Name = 'Timing-Allow-Origin'; Pattern = 'Timing-Allow-Origin' },
        @{ Name = 'Server-Timing'; Pattern = 'Server-Timing' }
    )
    foreach ($f in $files) {
        if ($f.Extension -notin $Extensions) { continue }
        $content = Get-Content -LiteralPath $f.FullName -Raw -ErrorAction SilentlyContinue
        if (-not $content) { continue }
        $missing = @()
        foreach ($h in $requiredHeaders) {
            if ($content -notmatch $h.Pattern) {
                $missing += $h.Name
            }
        }
        if ($missing.Count -gt 0) {
            $offenders += [PSCustomObject]@{ File = $f.Name; Path = $f.FullName; Reason = (Get-LocaleMessage -Key 'gsync.msg.contentGate.performanceHeadersMissing' -MessageArgs @($f.Name, ($missing -join ', '))) }
        }
    }
    return [PSCustomObject]@{ Gate = 'performanceHeaders'; Offenders = @($offenders); Count = $offenders.Count }
}

function Test-ContentGateAccessibilityHeaders {
    <#
    .SYNOPSIS
        Validates accessibility headers in HTML/JS/TS/JSON config files.
    .DESCRIPTION
        Scans files for accessibility headers (X-UA-Compatible, etc.)
        Reports missing accessibility headers in web-facing files.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][object[]]$Files,
        [string[]]$Extensions = @('.html','.htm','.js','.ts','.json','.webmanifest')
    )
    $Files = @(ConvertTo-GSyncFileInfos -Files $Files)
    $offenders = @()
    $requiredHeaders = @(
        @{ Name = 'X-UA-Compatible'; Pattern = 'X-UA-Compatible' }
    )
    foreach ($f in $files) {
        if ($f.Extension -notin $Extensions) { continue }
        $content = Get-Content -LiteralPath $f.FullName -Raw -ErrorAction SilentlyContinue
        if (-not $content) { continue }
        $missing = @()
        foreach ($h in $requiredHeaders) {
            if ($content -notmatch $h.Pattern) {
                $missing += $h.Name
            }
        }
        if ($missing.Count -gt 0) {
            $offenders += [PSCustomObject]@{ File = $f.Name; Path = $f.FullName; Reason = (Get-LocaleMessage -Key 'gsync.msg.contentGate.accessibilityHeadersMissing' -MessageArgs @($f.Name, ($missing -join ', '))) }
        }
    }
    return [PSCustomObject]@{ Gate = 'accessibilityHeaders'; Offenders = @($offenders); Count = $offenders.Count }
}

function Invoke-ContentGate {
    <#
    .SYNOPSIS
        Runs all enabled content gate types against a file set.
    .DESCRIPTION
        Dispatches to the appropriate gate function based on gate type name.
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)][object[]]$Files,
        [string[]]$GateTypes = @('licenseHeader', 'schemaOrg', 'priceValidation', 'securityHeaders', 'performanceHeaders', 'accessibilityHeaders'),
        [object]$Config = @{}
    )
    $findings = @()
    $fileInfos = @($Files | ForEach-Object {
            if ($_ -is [System.IO.FileInfo]) { $_ }
            else { Get-Item -LiteralPath ([string]$_) -ErrorAction SilentlyContinue }
        } | Where-Object { $null -ne $_ })
    $gateRoots = @((Join-Path (Split-Path -Parent $PSScriptRoot) 'Modules'))
    if ($Config -and $Config.contentGate -and $Config.contentGate.gatePaths) { $gateRoots += @($Config.contentGate.gatePaths) }
    Import-ContentGateTypes -Roots $gateRoots
    foreach ($gt in $GateTypes) {
        switch ($gt) {
            'licenseHeader' {
                $exts = @('.ps1','.psm1','.js','.ts','.py','.java','.cpp','.hpp','.cs','.go','.rs')
                if ($Config -and $Config.contentGate -and $Config.contentGate.textExtensions) {
                    $exts = @($Config.contentGate.textExtensions)
                }
                $result = Test-ContentGateLicenseHeader -Files $fileInfos -Extensions $exts
                if ($result.Count -gt 0) {
                    $findings += [PSCustomObject]@{ Gate = 'licenseHeader'; Offenders = @($result.Offenders); Count = $result.Count }
                }
            }
            'schemaOrg' {
                $exts = @('.html','.htm','.json','.jsonld')
                $result = Test-ContentGateSchemaOrg -Files $fileInfos -Extensions $exts
                if ($result.Count -gt 0) {
                    $findings += [PSCustomObject]@{ Gate = 'schemaOrg'; Offenders = @($result.Offenders); Count = $result.Count }
                }
            }
            'priceValidation' {
                $exts = @('.json','.jsonld','.html','.htm')
                $result = Test-ContentGatePriceValidation -Files $fileInfos -Extensions $exts
                if ($result.Count -gt 0) {
                    $findings += [PSCustomObject]@{ Gate = 'priceValidation'; Offenders = @($result.Offenders); Count = $result.Count }
                }
            }
            'securityHeaders' {
                $exts = @('.html','.htm','.js','.ts','.json','.webmanifest')
                $result = Test-ContentGateSecurityHeaders -Files $fileInfos -Extensions $exts
                if ($result.Count -gt 0) {
                    $findings += [PSCustomObject]@{ Gate = 'securityHeaders'; Offenders = @($result.Offenders); Count = $result.Count }
                }
            }
            'performanceHeaders' {
                $exts = @('.html','.htm','.js','.ts','.json','.webmanifest')
                $result = Test-ContentGatePerformanceHeaders -Files $fileInfos -Extensions $exts
                if ($result.Count -gt 0) {
                    $findings += [PSCustomObject]@{ Gate = 'performanceHeaders'; Offenders = @($result.Offenders); Count = $result.Count }
                }
            }
            'accessibilityHeaders' {
                $exts = @('.html','.htm','.js','.ts','.json','.webmanifest')
                $result = Test-ContentGateAccessibilityHeaders -Files $fileInfos -Extensions $exts
                if ($result.Count -gt 0) {
                    $findings += [PSCustomObject]@{ Gate = 'accessibilityHeaders'; Offenders = @($result.Offenders); Count = $result.Count }
                }
            }
            default {
                $modulePath = $null
                if ($script:ContentGateRegistry.ContainsKey([string]$gt)) { $modulePath = [string]$script:ContentGateRegistry[[string]$gt] }
                if ($modulePath -and (Test-Path -LiteralPath $modulePath -PathType Leaf)) {
                    $gateModule = Import-Module $modulePath -Force -DisableNameChecking -PassThru -ErrorAction Stop
                    if ($gateModule -and ($gateModule.ExportedFunctions.Keys -contains 'Invoke-ContentGateType')) {
                        $result = & $gateModule { param($GateType, $Files, $Config) Invoke-ContentGateType -GateType $GateType -Files $Files -Config $Config } $gt $fileInfos $Config
                        if ($result -and @($result).Count -gt 0) {
                            $findings += [PSCustomObject]@{ Gate = [string]$gt; Offenders = @($result.Offenders); Count = @($result).Count }
                        }
                    }
                }
            }
        }
    }
    return [PSCustomObject]@{ GatesRun = @($GateTypes); TotalFindings = $findings.Count; Findings = @($findings) }
}

Export-ModuleMember -Function @('Test-ContentGateLicenseHeader', 'Test-ContentGateSchemaOrg', 'Test-ContentGatePriceValidation', 'Test-ContentGateSecurityHeaders', 'Test-ContentGatePerformanceHeaders', 'Test-ContentGateAccessibilityHeaders', 'Invoke-ContentGate', 'Register-ContentGateType', 'Get-ContentGateTypes', 'Import-ContentGateTypes')