#Requires -Version 5.1
Set-StrictMode -Version 1.0

# PluginSecurity.psm1 — optional signature gate for third-party plugins.
#
# Symmetry with the rest of _Sync: controls are OFF by default so existing
# installs keep working, but when an operator turns them on they FAIL CLOSED.
# Verification uses an RSA public key shipped in config (or env), so no
# private key or shared secret ever lives in the repository.

function Get-GSyncPluginPublicKeys {
    [CmdletBinding()]
    param($Config = $null)
    $keys = @()
    if ($Config -and $Config.plugins -and $Config.plugins.trustedPublicKeys) {
        $keys += @($Config.plugins.trustedPublicKeys | Where-Object { $_ })
    }
    $envKeys = [string][Environment]::GetEnvironmentVariable('GSYNC_PLUGIN_PUBLIC_KEYS')
    if ($envKeys) { $keys += @($envKeys -split ';' | Where-Object { $_ }) }
    return @($keys | Select-Object -Unique)
}

function Get-GSyncPluginSignaturePath {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$ModulePath)
    return [System.IO.Path]::ChangeExtension($ModulePath, '.sig')
}

function Test-GSyncPluginSignature {
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory)][string]$ModulePath,
        [Parameter(Mandatory)][string]$PublicKeyXml
    )
    if (-not (Test-Path -LiteralPath $ModulePath -PathType Leaf)) { return $false }
    $sigPath = Get-GSyncPluginSignaturePath -ModulePath $ModulePath
    if (-not (Test-Path -LiteralPath $sigPath -PathType Leaf)) { return $false }
    try {
        $signature = [Convert]::FromBase64String((Get-Content -LiteralPath $sigPath -Raw).Trim())
        $data = [System.IO.File]::ReadAllBytes($ModulePath)
        $rsa = [System.Security.Cryptography.RSA]::Create()
        try {
            $rsa.FromXmlString($PublicKeyXml)
            return [bool]$rsa.VerifyData($data, $signature,
                [System.Security.Cryptography.HashAlgorithmName]::SHA256,
                [System.Security.Cryptography.RSASignaturePadding]::Pkcs1)
        } finally { $rsa.Dispose() }
    } catch { return $false }
}

function Test-GSyncPluginSignatures {
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [object[]]$Plugins = @(),
        $Config = $null,
        [switch]$RequireSignature
    )
    if (-not $RequireSignature) {
        return [PSCustomObject]@{ Passed = $true; Findings = @() }
    }
    $keys = @(Get-GSyncPluginPublicKeys -Config $Config)
    if ($keys.Count -eq 0) {
        return [PSCustomObject]@{
            Passed = $false
            Findings = @('plugins.requireSignature=true but no trusted RSA public key is configured')
        }
    }
    $findings = @()
    foreach ($p in @($Plugins)) {
        $valid = $false
        foreach ($key in $keys) {
            if (Test-GSyncPluginSignature -ModulePath ([string]$p.Path) -PublicKeyXml ([string]$key)) { $valid = $true; break }
        }
        if (-not $valid) {
            $findings += "Plugin '$($p.Name)' has a missing or invalid signature"
        }
    }
    return [PSCustomObject]@{ Passed = ($findings.Count -eq 0); Findings = @($findings) }
}

Export-ModuleMember -Function @(
    'Get-GSyncPluginPublicKeys', 'Get-GSyncPluginSignaturePath',
    'Test-GSyncPluginSignature', 'Test-GSyncPluginSignatures'
)
