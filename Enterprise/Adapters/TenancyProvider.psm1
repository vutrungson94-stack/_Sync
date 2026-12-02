#Requires -Version 5.1
Set-StrictMode -Version 1.0

# TenancyProvider.psm1 — env-based tenancy adapter implementing TenancyContract.
#
# Keeps tenants in process memory. Reads GSYNC_TENANT_ID for the current tenant
# and GSYNC_TENANT_LIST (comma-separated) for additional tenant IDs.

$script:Tenants = @{
    'default' = [pscustomobject]@{ Id = 'default'; Name = 'Default tenant'; Settings = @{} }
}
$script:CurrentTenant = if ($env:GSYNC_TENANT_ID) { $env:GSYNC_TENANT_ID } else { 'default' }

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
