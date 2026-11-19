#Requires -Version 5.1
Set-StrictMode -Version 1.0

# LicensingContract.psm1 — license and entitlement skeleton.
#
# CONTRACT:
#   Get-License            -> @{ Tier; Customer; ExpiresAt; Features }
#   Test-FeatureEnabled    -> bool (feature name)
#   Get-Entitlements       -> string[] (feature names enabled for this license)
#
# Skeleton reads $env:GSYNC_LICENSE_KEY or a file at $env:GSYNC_LICENSE_FILE
# and defaults to a perpetual "community" license with every feature enabled,
# so the tool keeps working without a license server. Real impl validates
# signature + expiry against a license server.

$script:LicenseCache = $null

function Get-License {
    [CmdletBinding()]
    param()
    if ($script:LicenseCache) { return $script:LicenseCache }
    $key = $env:GSYNC_LICENSE_KEY
    $file = $env:GSYNC_LICENSE_FILE
    if (-not $key -and $file -and (Test-Path -LiteralPath $file -PathType Leaf)) {
        $key = (Get-Content -LiteralPath $file -Raw).Trim()
    }
    $tier = 'community'
    $expires = $null
    $features = @('*')
    if ($key -and $key -match '^ent-(?<tier>\w+)-(?<exp>\d{8})$') {
        $tier = $Matches['tier']
        try { $expires = [datetime]::ParseExact($Matches['exp'], 'yyyyMMdd', $null) } catch { $expires = $null }
    }
    $lic = [pscustomobject]@{
        Tier       = $tier
        Customer   = if ($env:GSYNC_LICENSE_CUSTOMER) { $env:GSYNC_LICENSE_CUSTOMER } else { 'unlicensed' }
        ExpiresAt  = $expires
        Features   = $features
        Key        = $key
    }
    $script:LicenseCache = $lic
    return $lic
}

function Reset-LicenseCache { $script:LicenseCache = $null }

function Test-FeatureEnabled {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Feature,
        [switch]$Strict
    )
    if ($Strict) { throw [System.NotImplementedException]::new('Test-FeatureEnabled: wire license server') }
    $lic = Get-License
    if ($lic.Features -contains '*') { return $true }
    return ($lic.Features -contains $Feature)
}

function Get-Entitlements {
    [CmdletBinding()]
    param([switch]$Strict)
    if ($Strict) { throw [System.NotImplementedException]::new('Get-Entitlements: wire license server') }
    return @(Get-License).Features
}

Export-ModuleMember -Function @('Get-License', 'Reset-LicenseCache', 'Test-FeatureEnabled', 'Get-Entitlements')