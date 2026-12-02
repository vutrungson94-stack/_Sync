#Requires -Version 5.1
Set-StrictMode -Version 1.0

# AuthProvider.psm1 — env-based auth adapter implementing AuthContract.
#
# Reads the current principal from GSYNC_USER_ID / GSYNC_USER_NAME /
# GSYNC_USER_EMAIL / GSYNC_USER_ROLES / GSYNC_TENANT_ID environment variables,
# so the auth contract is usable without wiring an external IdP. Permission
# checks delegate to RbacContract's Test-RolePermission.

$script:AuthPrincipal = $null

function Get-CurrentUser {
    [CmdletBinding()]
    param([switch]$Strict)
    if ($Strict) { throw [System.NotImplementedException]::new('Get-CurrentUser: wire an IdP (SAML/OIDC)') }
    if ($script:AuthPrincipal) { return $script:AuthPrincipal }
    $id = if ($env:GSYNC_USER_ID) { $env:GSYNC_USER_ID } else { 'anonymous' }
    $name = if ($env:GSYNC_USER_NAME) { $env:GSYNC_USER_NAME } else { 'Anonymous' }
    $roles = if ($env:GSYNC_USER_ROLES) { @($env:GSYNC_USER_ROLES -split ',') } else { @('admin') }
    return [pscustomobject]@{
        Id       = $id
        Name     = $name
        Email    = if ($env:GSYNC_USER_EMAIL) { $env:GSYNC_USER_EMAIL } else { '' }
        Roles    = $roles
        TenantId = if ($env:GSYNC_TENANT_ID) { $env:GSYNC_TENANT_ID } else { 'default' }
    }
}

function Set-CurrentUser {
    [CmdletBinding()]
    param([Parameter(Mandatory)][object]$Principal)
    $script:AuthPrincipal = $Principal
}

function Test-Permission {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Action,
        [string]$Resource = '*',
        [switch]$Strict
    )
    if ($Strict) { throw [System.NotImplementedException]::new('Test-Permission: wire RBAC') }
    $user = Get-CurrentUser
    foreach ($role in @($user.Roles)) {
        if (Get-Command Test-RolePermission -ErrorAction SilentlyContinue) {
            if (Test-RolePermission -Role $role -Action $Action -Resource $Resource) { return $true }
        }
    }
    return $false
}

function Invoke-SsoCallback {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Provider,
        [Parameter(Mandatory)][string]$Code,
        [switch]$Strict
    )
    if ($Strict) { throw [System.NotImplementedException]::new('Invoke-SsoCallback: wire SSO provider') }
    return [pscustomobject]@{
        Token     = "sso-token-$Provider"
        ExpiresAt = (Get-Date).AddHours(1)
        User      = Get-CurrentUser
    }
}

function New-AuthToken {
    [CmdletBinding()]
    param([Parameter(Mandatory)][object]$User, [switch]$Strict)
    if ($Strict) { throw [System.NotImplementedException]::new('New-AuthToken: wire token issuer') }
    return "auth-token-$($User.Id)"
}

function Revoke-AuthToken {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Token, [switch]$Strict)
    if ($Strict) { throw [System.NotImplementedException]::new('Revoke-AuthToken: wire token store') }
    $script:AuthPrincipal = $null
}

Export-ModuleMember -Function @('Get-CurrentUser', 'Set-CurrentUser', 'Test-Permission', 'Invoke-SsoCallback', 'New-AuthToken', 'Revoke-AuthToken')
