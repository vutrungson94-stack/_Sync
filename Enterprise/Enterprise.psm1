#Requires -Version 5.1
Set-StrictMode -Version 1.0

# Enterprise.psm1 — index module for the enterprise skeleton.
#
# This module is NOT part of the sync live path. It is loaded on demand when
# $Config.enterprise.enabled is true, and exposes the contracts an enterprise
# deployment needs: auth, audit, secrets, licensing, RBAC, tenancy, HTTP API.
#
# Usage:
#   Import-Module (Join-Path $PSScriptRoot 'Enterprise/Enterprise.psm1') -Force
#   $user = Get-CurrentUser
#   Test-Permission -Action 'sync:run' -Resource '*'

$root = $PSScriptRoot
$contracts = Join-Path $root 'Contracts'
$adapters = Join-Path $root 'Adapters'

foreach ($f in @(
        'AuthContract.psm1',
        'AuditLogContract.psm1',
        'SecretsContract.psm1',
        'LicensingContract.psm1',
        'RbacContract.psm1',
        'TenancyContract.psm1',
        'ApiContract.psm1'
    )) {
    $p = Join-Path $contracts $f
    if (Test-Path -LiteralPath $p -PathType Leaf) {
        Import-Module $p -Force -DisableNameChecking -ErrorAction Stop
    }
}

foreach ($f in @(
        'EnvSecretsProvider.psm1',
        'FileAuditStore.psm1',
        'LocalLicenseProvider.psm1',
        'AuthProvider.psm1',
        'TenancyProvider.psm1',
        'ApiProvider.psm1'
    )) {
    $p = Join-Path $adapters $f
    if (Test-Path -LiteralPath $p -PathType Leaf) {
        Import-Module $p -Force -DisableNameChecking -ErrorAction SilentlyContinue
    }
}

Export-ModuleMember -Function @(
    'Get-CurrentUser', 'Set-CurrentUser', 'Test-Permission', 'Invoke-SsoCallback', 'New-AuthToken', 'Revoke-AuthToken',
    'Get-AuditPath', 'Set-AuditPath', 'Write-AuditEntry', 'Get-AuditTrail', 'Test-AuditIntegrity',
    'Get-SecretProvider', 'Get-Secret', 'Set-Secret', 'Test-SecretExists',
    'Get-License', 'Reset-LicenseCache', 'Test-FeatureEnabled', 'Get-Entitlements',
    'Get-DefaultRoles', 'Get-Role', 'Test-RolePermission', 'Add-Role',
    'Get-TenantContext', 'Set-TenantContext', 'New-Tenant', 'Get-TenantList', 'Reset-Tenancy',
    'Register-ApiRoute', 'Get-ApiRoutes', 'Clear-ApiRoutes', 'Start-ApiServer', 'Get-OpenApiSpec',
    'Get-EnvSecret', 'Set-EnvSecret', 'Test-EnvSecret',
    'Add-AuditEntry', 'Read-AuditEntries', 'Test-AuditChain', 'Get-AuditFile', 'Set-AuditFile',
    'Get-LocalLicense', 'Test-LocalLicenseValid'
)