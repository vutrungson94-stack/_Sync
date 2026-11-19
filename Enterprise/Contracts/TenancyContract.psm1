#Requires -Version 5.1
Set-StrictMode -Version 1.0

# TenancyContract.psm1 — multi-tenant context skeleton.
#
# CONTRACT:
#   Get-TenantContext   -> @{ Id; Name; Settings }
#   Set-TenantContext   -> void
#   New-Tenant          -> tenant object
#   Get-TenantList      -> string[]
#
# Skeleton keeps a single "default" tenant in process memory. Real impl
# persists tenants and isolates their config/audit/metrics.

$script:Tenants = @{
    'default' = [pscustomobject]@{ Id = 'default'; Name = 'Default tenant'; Settings = @{} }
}
$script:CurrentTenant = 'default'

function Get-TenantContext {
    [CmdletBinding()]
    param()
    return $script:Tenants[$script:CurrentTenant]
}

function Set-TenantContext {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$TenantId)
    if (-not $script:Tenants.ContainsKey($TenantId)) {
        throw [System.ArgumentException]::new("Unknown tenant: $TenantId")
    }
    $script:CurrentTenant = $TenantId
}

function New-Tenant {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Id,
        [string]$Name = $Id,
        [hashtable]$Settings = @{}
    )
    if ($script:Tenants.ContainsKey($Id)) {
        throw [System.ArgumentException]::new("Tenant already exists: $Id")
    }
    $t = [pscustomobject]@{ Id = $Id; Name = $Name; Settings = $Settings }
    $script:Tenants[$Id] = $t
    return $t
}

function Get-TenantList { return @($script:Tenants.Keys) }

function Reset-Tenancy { $script:Tenants = @{ 'default' = [pscustomobject]@{ Id = 'default'; Name = 'Default tenant'; Settings = @{} } }; $script:CurrentTenant = 'default' }

Export-ModuleMember -Function @('Get-TenantContext', 'Set-TenantContext', 'New-Tenant', 'Get-TenantList', 'Reset-Tenancy')