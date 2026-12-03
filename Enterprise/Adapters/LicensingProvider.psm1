#Requires -Version 5.1
Set-StrictMode -Version 1.0

# Enterprise/Adapters/LicensingProvider.psm1 — license adapter implementation.
#
# Implements LicensingContract using local file/env or remote license server.
# Supports: community (default), professional, enterprise tiers with feature gating.

$script:LicensingCache = $null
$script:CacheTtlSec = 300

function Get-LicensingConfig {
    [CmdletBinding()]
    param([hashtable]$Config)
    if (-not $Config -or -not $Config.enterprise -or -not $Config.enterprise.licensing) {
        return @{ provider = 'local'; tier = 'community'; features = @('*') }
    }
    return $Config.enterprise.licensing
}

function Get-License {
    [CmdletBinding()]
    param(
        [hashtable]$Config = @{},
        [switch]$ForceRefresh
    )

    if ($script:LicensingCache -and -not $ForceRefresh) {
        $cached = $script:LicensingCache
        if ($cached.ExpiresAt -and $cached.ExpiresAt -lt (Get-Date)) {
            # Cache expired
            $script:LicensingCache = $null
        } else {
            return $cached
        }
    }

    $cfg = Get-LicensingConfig -Config $Config
    $provider = $cfg.provider
    $key = $env:GSYNC_LICENSE_KEY
    $file = $env:GSYNC_LICENSE_FILE

    # Resolve key from file if not in env
    if (-not $key -and $file -and (Test-Path -LiteralPath $file -PathType Leaf)) {
        $key = (Get-Content -LiteralPath $file -Raw).Trim()
    }

    # Parse key format: ent-<tier>-<expiresYYYYMMDD> or legacy format
    $tier = 'community'
    $expiresAt = $null
    $features = @('*')
    $customer = 'unlicensed'
    $isValid = $false
    $validationError = $null

    if ($key) {
        if ($key -match '^ent-(?<tier>\w+)-(?<exp>\d{8})$') {
            $tier = $Matches['tier']
            try {
                $expiresAt = [datetime]::ParseExact($Matches['exp'], 'yyyyMMdd', $null)
            } catch { $expiresAt = $null }
            $isValid = $true
            # Map tier to features
            switch ($tier) {
                'professional' { $features = @('sync', 'deploy', 'contentGate', 'metrics', 'hooks', 'plugins') }
                'enterprise'   { $features = @('*') }
                default        { $features = @('sync', 'contentGate') }
            }
        } elseif ($key -match '^([A-Z0-9]{32})$') {
            # Legacy 32-char hex key - treat as professional
            $tier = 'professional'
            $isValid = $true
            $features = @('sync', 'deploy', 'contentGate', 'metrics', 'hooks', 'plugins')
        } else {
            $validationError = "Invalid license key format"
        }
    }

    # Check expiry
    if ($expiresAt -and $expiresAt -lt (Get-Date)) {
        $isValid = $false
        $validationError = "License expired on $($expiresAt.ToString('yyyy-MM-dd'))"
        $tier = 'expired'
        $features = @()
    }

    # Customer from env
    if ($env:GSYNC_LICENSE_CUSTOMER) { $customer = $env:GSYNC_LICENSE_CUSTOMER }

    # If provider is 'remote', validate against license server (stub)
    if ($provider -eq 'remote' -and $isValid) {
        # TODO: Implement remote validation against license server
        # For now, treat as valid if key format is correct
    }

    $lic = [pscustomobject]@{
        Tier       = $tier
        Customer   = $customer
        ExpiresAt  = $expiresAt
        Features   = $features
        Key        = $key
        IsValid    = $isValid
        Provider   = $provider
        ValidationError = $validationError
    }

    if ($isValid) {
        $script:LicensingCache = $lic
    }
    return $lic
}

function Reset-LicenseCache {
    $script:LicensingCache = $null
}

function Test-FeatureEnabled {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Feature,
        [hashtable]$Config = @{},
        [switch]$Strict
    )
    if ($Strict) { throw [System.NotImplementedException]::new('Test-FeatureEnabled: wire license server') }
    $lic = Get-License -Config $Config
    if (-not $lic.IsValid) { return $false }
    if ($lic.Features -contains '*') { return $true }
    return ($lic.Features -contains $Feature)
}

function Get-Entitlements {
    [CmdletBinding()]
    param(
        [hashtable]$Config = @{},
        [switch]$Strict
    )
    if ($Strict) { throw [System.NotImplementedException]::new('Get-Entitlements: wire license server') }
    $lic = Get-License -Config $Config
    if (-not $lic.IsValid) { return @() }
    return @($lic.Features)
}

function Get-LicenseStatus {
    [CmdletBinding()]
    param([hashtable]$Config = @{})
    $lic = Get-License -Config $Config
    return [pscustomobject]@{
        Tier         = $lic.Tier
        Customer     = $lic.Customer
        ExpiresAt    = $lic.ExpiresAt
        IsValid      = $lic.IsValid
        Provider     = $lic.Provider
        Features     = $lic.Features
        ValidationError = $lic.ValidationError
    }
}

Export-ModuleMember -Function @(
    'Get-License',
    'Reset-LicenseCache',
    'Test-FeatureEnabled',
    'Get-Entitlements',
    'Get-LicenseStatus'
)