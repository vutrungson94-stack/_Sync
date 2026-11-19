#Requires -Version 5.1
Set-StrictMode -Version 1.0

# AuthContract.psm1 — enterprise authentication skeleton.
#
# CONTRACT (what a real implementation must provide):
#   Get-CurrentUser          -> @{ Id; Name; Email; Roles; TenantId }
#   Test-Permission          -> bool  (action, resource)
#   Invoke-SsoCallback       -> @{ Token; ExpiresAt; User }
#   New-AuthToken            -> string (opaque token)
#   Revoke-AuthToken         -> void
#
# The skeleton returns an anonymous principal with full rights so that the
# rest of the tool keeps working when no IdP is configured. Every function
# is marked # SKELETON and throws NotImplementedException only when called
# with -Strict (used by tests that assert the contract is unimplemented).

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
    # Skeleton: allow everything. Real impl consults RbacContract.
    return $true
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
        Token     = "skeleton-token-$Provider"
        ExpiresAt = (Get-Date).AddHours(1)
        User      = Get-CurrentUser
    }
}

function New-AuthToken {
    [CmdletBinding()]
    param([Parameter(Mandatory)][object]$User, [switch]$Strict)
    if ($Strict) { throw [System.NotImplementedException]::new('New-AuthToken: wire token issuer') }
    return "skeleton-token-$($User.Id)"
}

function Revoke-AuthToken {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Token, [switch]$Strict)
    if ($Strict) { throw [System.NotImplementedException]::new('Revoke-AuthToken: wire token store') }
}

Export-ModuleMember -Function @('Get-CurrentUser', 'Set-CurrentUser', 'Test-Permission', 'Invoke-SsoCallback', 'New-AuthToken', 'Revoke-AuthToken')