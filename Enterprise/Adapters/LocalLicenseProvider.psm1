#Requires -Version 5.1
Set-StrictMode -Version 1.0

# LocalLicenseProvider.psm1 — license from file or environment.
# Real, usable today. Reads $env:GSYNC_LICENSE_FILE or a default path.

function Get-LocalLicense {
    [CmdletBinding()]
    param([string]$Path)
    if (-not $Path) {
        if ($env:GSYNC_LICENSE_FILE) { $Path = $env:GSYNC_LICENSE_FILE }
        else { $Path = Join-Path ([System.IO.Path]::GetTempPath()) 'gsync-license.json' }
    }
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        return [pscustomobject]@{ Tier = 'community'; Customer = 'unlicensed'; Features = @('*'); ExpiresAt = $null; Path = $Path; Found = $false }
    }
    try {
        $raw = Get-Content -LiteralPath $Path -Raw | ConvertFrom-Json
        return [pscustomobject]@{
            Tier       = if ($raw.tier) { $raw.tier } else { 'community' }
            Customer   = if ($raw.customer) { $raw.customer } else { 'unlicensed' }
            Features   = if ($raw.features) { @($raw.features) } else { @('*') }
            ExpiresAt  = if ($raw.expiresAt) { [datetime]$raw.expiresAt } else { $null }
            Path       = $Path
            Found      = $true
        }
    }
    catch {
        return [pscustomobject]@{ Tier = 'community'; Customer = 'unlicensed'; Features = @('*'); ExpiresAt = $null; Path = $Path; Found = $false; Error = $_.Exception.Message }
    }
}

function Test-LocalLicenseValid {
    [CmdletBinding()]
    param([string]$Path)
    $lic = Get-LocalLicense -Path $Path
    if (-not $lic.Found) { return $true }   # community default is always valid
    if ($lic.ExpiresAt -and $lic.ExpiresAt -lt (Get-Date)) { return $false }
    return $true
}

Export-ModuleMember -Function @('Get-LocalLicense', 'Test-LocalLicenseValid')