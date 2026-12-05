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

function Get-EnterpriseAdapters {
    [CmdletBinding()]
    [OutputType([System.IO.FileInfo[]])]
    param([string]$AdaptersDir = (Join-Path $PSScriptRoot 'Adapters'))
    if (-not (Test-Path -LiteralPath $AdaptersDir -PathType Container)) { return @() }
    $priority = @(
        'EnvSecretsProvider.psm1',
        'FileAuditStore.psm1',
        'LocalLicenseProvider.psm1',
        'AuthProvider.psm1',
        'TenancyProvider.psm1',
        'ApiProvider.psm1',
        'LicensingProvider.psm1',
        'RbacProvider.psm1'
    )
    $files = @(Get-ChildItem -LiteralPath $AdaptersDir -Filter '*.psm1' -File -ErrorAction SilentlyContinue)
    $sorted = @($files | Sort-Object @{ Expression = { $idx = $priority.IndexOf($_.Name); if ($idx -lt 0) { $idx = 999 }; $idx } }, Name)
    return $sorted
}

function Import-EnterpriseAdapters {
    [CmdletBinding()]
    param(
        [string]$AdaptersDir = (Join-Path $PSScriptRoot 'Adapters'),
        [switch]$IncludeOptional,
        [string[]]$AdditionalPath = @()
    )
    $optional = @('LicensingProvider.psm1', 'RbacProvider.psm1')
    foreach ($f in @(Get-EnterpriseAdapters -AdaptersDir $AdaptersDir)) {
        if (-not $IncludeOptional -and ($optional -contains $f.Name)) { continue }
        Import-Module $f.FullName -Force -DisableNameChecking -Scope Global -ErrorAction SilentlyContinue
    }
    $extraDirs = @($AdditionalPath | Where-Object { $_ })
    $extra = [string][Environment]::GetEnvironmentVariable('GSYNC_ENTERPRISE_ADAPTER_PATH')
    if ($extra) { $extraDirs += @($extra -split ';' | Where-Object { $_ }) }
    foreach ($dir in $extraDirs) {
        if (Test-Path -LiteralPath $dir -PathType Container) {
            foreach ($f in @(Get-ChildItem -LiteralPath $dir -Filter '*.psm1' -File -ErrorAction SilentlyContinue)) {
                Import-Module $f.FullName -Force -DisableNameChecking -Scope Global -ErrorAction SilentlyContinue
            }
        }
    }
}

Import-EnterpriseAdapters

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
    'Get-LocalLicense', 'Test-LocalLicenseValid',
    'Get-EnterpriseAdapters', 'Import-EnterpriseAdapters'
)