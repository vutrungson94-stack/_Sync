#Requires -Version 5.1
Set-StrictMode -Version 1.0

# RbacContract.psm1 — role-based access control skeleton.
#
# CONTRACT:
#   Get-Role            -> @{ Name; Permissions }
#   Test-RolePermission -> bool (role, action, resource)
#   Get-DefaultRoles    -> string[]
#
# Skeleton ships four built-in roles with a permission matrix. Real impl
# loads roles from a store and supports custom roles.

$script:RbacRoles = @{
    'admin'    = @('*')
    'operator' = @('sync:run', 'deploy:run', 'config:read', 'audit:read')
    'viewer'   = @('config:read', 'audit:read', 'metrics:read')
    'auditor'  = @('audit:read', 'audit:export', 'metrics:read')
}

function Get-DefaultRoles { return @('admin', 'operator', 'viewer', 'auditor') }

function Get-Role {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Name)
    if (-not $script:RbacRoles.ContainsKey($Name)) { return $null }
    return [pscustomobject]@{ Name = $Name; Permissions = $script:RbacRoles[$Name] }
}

function Test-RolePermission {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Role,
        [Parameter(Mandatory)][string]$Action,
        [string]$Resource = '*'
    )
    $r = Get-Role -Name $Role
    if (-not $r) { return $false }
    if ($r.Permissions -contains '*') { return $true }
    if ($r.Permissions -contains $Action) { return $true }
    # Wildcard action: "sync:*" matches "sync:run"
    $prefix = ($Action -split ':')[0]
    if ($r.Permissions -contains "${prefix}:*") { return $true }
    return $false
}

function Add-Role {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Name,
        [string[]]$Permissions = @()
    )
    $script:RbacRoles[$Name] = $Permissions
}

Export-ModuleMember -Function @('Get-DefaultRoles', 'Get-Role', 'Test-RolePermission', 'Add-Role')