#Requires -Version 5.1
Set-StrictMode -Version 1.0

# Enterprise/Adapters/RbacProvider.psm1 — RBAC adapter implementation.
#
# Implements the RbacContract using config-driven roles with optional
# external store (file/JSON). Supports role inheritance, caching, and
# runtime role assignment via GSYNC_ROLE env or config.

$script:RbacCache = @{}
$script:CacheExpiry = @{}
$script:CacheTtlSec = 300  # 5 minutes default

function Get-RbacRoles {
    [CmdletBinding()]
    param(
        $Config = $null,
        [switch]$ForceRefresh
    )
    # Build cache key from config hash
    $cacheKey = 'roles'
    if ($Config -and $Config.enterprise -and $Config.enterprise.rbac) {
        $cacheKey += "_$($Config.enterprise.rbac.role)_$($Config.enterprise.rbac.customRoles.Count)"
    }
    if (-not $ForceRefresh -and $script:RbacCache.ContainsKey($cacheKey) -and
        $script:CacheExpiry[$cacheKey] -gt (Get-Date)) {
        return $script:RbacCache[$cacheKey]
    }

    # Start with built-in roles from contract
    $roles = @{
        'admin'    = @('*')
        'operator' = @('sync:run', 'deploy:run', 'config:read', 'audit:read')
        'viewer'   = @('config:read', 'audit:read', 'metrics:read')
        'auditor'  = @('audit:read', 'audit:export', 'metrics:read')
    }

    # Merge custom roles from config if available
    if ($Config -and $Config.enterprise -and $Config.enterprise.rbac -and $Config.enterprise.rbac.customRoles) {
        foreach ($cr in $Config.enterprise.rbac.customRoles) {
            if ($cr.name -and $cr.permissions) {
                $roles[$cr.name] = @($cr.permissions)
            }
        }
    }

    # Load from external file if specified
    if ($Config -and $Config.enterprise -and $Config.enterprise.rbac -and $Config.enterprise.rbac.storePath) {
        $path = [string]$Config.enterprise.rbac.storePath
        if (-not [System.IO.Path]::IsPathRooted($path)) {
            # Try multiple locations: current dir, parent dir, repo root
            $candidates = @(
                (Get-Location).Path,                    # current dir
                (Get-Item -Path (Get-Location).Path -ErrorAction SilentlyContinue).Parent.FullName,  # parent dir
                (Get-Item -Path (Get-Location).Path -ErrorAction SilentlyContinue).Parent.Parent.FullName  # grandparent dir
            )
            $resolved = $null
            foreach ($base in $candidates) {
                $candidate = Join-Path $base $path
                if (Test-Path -LiteralPath $candidate -PathType Leaf) {
                    $resolved = $candidate
                    break
                }
            }
            if ($resolved) {
                $path = $resolved
            } else {
                # Fallback: try relative to current dir
                $path = Join-Path (Get-Location).Path $path
            }
        }
        if (Test-Path -LiteralPath $path -PathType Leaf) {
            try {
                $ext = Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json
                if ($ext -and $ext.roles) {
                    foreach ($r in $ext.roles) {
                        if ($r.name -and $r.permissions) {
                            $roles[$r.name] = @($r.permissions)
                        }
                    }
                }
            } catch {
                Write-Log (Get-LocaleMessage -Key 'gsync.msg.enterprise.rbac.loadFailed' -MessageArgs @($path, $_.Exception.Message)) -Level Warn
            }
        }
    }

    $script:RbacCache[$cacheKey] = $roles
    $script:CacheExpiry[$cacheKey] = (Get-Date).AddSeconds($script:CacheTtlSec)
    return $roles
}

function Get-RbacRole {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Name,
        $Config = $null,
        [switch]$ForceRefresh
    )
    $roles = Get-RbacRoles -Config $Config -ForceRefresh:$ForceRefresh
    if (-not $roles.ContainsKey($Name)) { return $null }
    return [pscustomobject]@{ Name = $Name; Permissions = $roles[$Name] }
}

function Test-RbacPermission {
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory)][string]$Role,
        [Parameter(Mandatory)][string]$Action,
        [string]$Resource = '*',
        $Config = $null,
        [switch]$ForceRefresh
    )
    $r = Get-RbacRole -Name $Role -Config $Config -ForceRefresh:$ForceRefresh
    if (-not $r) { return $false }
    if ($r.Permissions -contains '*') { return $true }
    if ($r.Permissions -contains $Action) { return $true }
    # Wildcard action: "sync:*" matches "sync:run"
    $prefix = ($Action -split ':')[0]
    if ($r.Permissions -contains "${prefix}:*") { return $true }
    return $false
}

function Add-RbacRole {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Name,
        [string[]]$Permissions = @(),
        $Config = $null
    )
    $roles = Get-RbacRoles -Config $Config -ForceRefresh
    $roles[$Name] = @($Permissions)
    # Update cache so subsequent ForceRefresh calls see the new role
    $cacheKey = 'roles'
    if ($Config -and $Config.enterprise -and $Config.enterprise.rbac) {
        $cacheKey += "_$($Config.enterprise.rbac.role)_$($Config.enterprise.rbac.customRoles.Count)"
    }
    $script:RbacCache[$cacheKey] = $roles
    $script:CacheExpiry[$cacheKey] = (Get-Date).AddSeconds($script:CacheTtlSec)
    return $true
}

function Get-DefaultRbacRoles { return @('admin', 'operator', 'viewer', 'auditor') }

function Test-Permission {
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        $Config = $null,
        [string]$Action = 'sync:run',
        [string]$Resource = '*',
        [string]$Actor = ''
    )
    # Delegate to EnterpriseBridge for consistency
    if (Get-Command Test-GSyncEnterprisePermission -ErrorAction SilentlyContinue) {
        return Test-GSyncEnterprisePermission -Config $Config -Action $Action
    }
    # Fallback using local role resolution
    $role = if ($Actor) { $Actor } else { [string][Environment]::GetEnvironmentVariable('GSYNC_ROLE') }
    if (-not $role) { $role = 'viewer' }
    return Test-RbacPermission -Role $role -Action $Action -Resource $Resource -Config $Config
}

function Clear-RbacCache {
    $script:RbacCache.Clear()
    $script:CacheExpiry.Clear()
}

Export-ModuleMember -Function @(
    'Get-RbacRoles',
    'Get-RbacRole',
    'Test-RbacPermission',
    'Add-RbacRole',
    'Get-DefaultRbacRoles',
    'Test-Permission',
    'Clear-RbacCache'
)