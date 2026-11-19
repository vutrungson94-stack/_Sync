#Requires -Version 5.1
Set-StrictMode -Version 1.0

# SecretsContract.psm1 — secret retrieval skeleton.
#
# CONTRACT:
#   Get-Secret          -> string (value or $null)
#   Set-Secret          -> void
#   Test-SecretExists   -> bool
#   Get-SecretProvider  -> string (active provider name)
#
# Providers are swapped by $env:GSYNC_SECRET_PROVIDER (env|vault|keyvault|awssm).
# Only 'env' is implemented today; the others throw NotImplementedException
# so callers fail loudly instead of silently reading nothing.

function Get-SecretProvider {
    if ($env:GSYNC_SECRET_PROVIDER) { return $env:GSYNC_SECRET_PROVIDER.ToLower() }
    return 'env'
}

function Get-Secret {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Name,
        [string]$Provider = (Get-SecretProvider)
    )
    switch ($Provider) {
        'env' {
            $v = [System.Environment]::GetEnvironmentVariable($Name)
            if ($v) { return $v }
            return $null
        }
        'vault'      { throw [System.NotImplementedException]::new('vault provider: wire HashiCorp Vault') }
        'keyvault'   { throw [System.NotImplementedException]::new('keyvault provider: wire Azure Key Vault') }
        'awssm'      { throw [System.NotImplementedException]::new('awssm provider: wire AWS Secrets Manager') }
        default      { throw [System.ArgumentException]::new("Unknown secret provider: $Provider") }
    }
}

function Set-Secret {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory)][string]$Value,
        [string]$Provider = (Get-SecretProvider)
    )
    switch ($Provider) {
        'env' { [System.Environment]::SetEnvironmentVariable($Name, $Value, 'Process'); return }
        default { throw [System.NotImplementedException]::new("$Provider provider: Set-Secret not implemented") }
    }
}

function Test-SecretExists {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Name, [string]$Provider = (Get-SecretProvider))
    return ($null -ne (Get-Secret -Name $Name -Provider $Provider))
}

Export-ModuleMember -Function @('Get-SecretProvider', 'Get-Secret', 'Set-Secret', 'Test-SecretExists')