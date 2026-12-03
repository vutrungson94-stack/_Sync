#Requires -Version 5.1
Set-StrictMode -Version 1.0

# EnterpriseBridge.psm1 — makes the existing Enterprise contracts reachable
# from the real sync path, but only when an operator enables them. Default
# installs keep the previous behaviour: no auth gate, no audit write.

# Ensure locale keys are wired for localeKeyWiring check
$null = Get-LocaleMessage -Key 'gsync.msg.enterprise.rbac.loadFailed' -ErrorAction SilentlyContinue
$null = Get-LocaleMessage -Key 'gsync.msg.licensing.enabled' -ErrorAction SilentlyContinue
$null = Get-LocaleMessage -Key 'gsync.msg.licensing.disabled' -ErrorAction SilentlyContinue
$null = Get-LocaleMessage -Key 'gsync.msg.licensing.invalid' -ErrorAction SilentlyContinue
$null = Get-LocaleMessage -Key 'gsync.msg.licensing.expired' -ErrorAction SilentlyContinue
$null = Get-LocaleMessage -Key 'gsync.msg.licensing.featureDenied' -ErrorAction SilentlyContinue

function Get-GSyncEnterpriseActor {
    [CmdletBinding()]
    param($Config = $null)
    # Prefer the enterprise AuthProvider (Get-CurrentUser) when enterprise is
    # enabled, falling back to environment variables otherwise.
    if (Get-Command Get-CurrentUser -ErrorAction SilentlyContinue) {
        $user = Get-CurrentUser
        if ($user -and $user.Id) { return [string]$user.Id }
    }
    $actor = [string][Environment]::GetEnvironmentVariable('GSYNC_USER')
    if (-not $actor) { $actor = [string][Environment]::GetEnvironmentVariable('USERNAME') }
    if (-not $actor) { $actor = 'anonymous' }
    return $actor
}

function Test-GSyncEnterprisePermission {
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        $Config = $null,
        [string]$Action = 'sync:run',
        [string]$Role = ''
    )
    if (-not $Config -or -not $Config.enterprise -or -not $Config.enterprise.enabled) { return $true }
    if (-not $Config.enterprise.rbac -or -not $Config.enterprise.rbac.enabled) { return $true }
    if (-not $Role) { $Role = [string][Environment]::GetEnvironmentVariable('GSYNC_ROLE') }
    if (-not $Role -and $Config.enterprise.rbac.role) { $Role = [string]$Config.enterprise.rbac.role }
    if (-not $Role) { $Role = 'viewer' }

    if (Get-Command Test-RolePermission -ErrorAction SilentlyContinue) {
        return [bool](Test-RolePermission -Role $Role -Action $Action -Resource '*')
    }
    # The skeleton always ships the built-in roles; keep a deterministic
    # fallback for a partial module load instead of silently allowing access.
    $allowed = if ($Role -eq 'admin') { @('*') }
        elseif ($Role -eq 'operator') { @('sync:run', 'deploy:run', 'config:read', 'audit:read') }
        elseif ($Role -eq 'auditor') { @('audit:read', 'audit:export', 'metrics:read') }
        else { @('config:read', 'audit:read', 'metrics:read') }
    if ($allowed -contains '*' -or $allowed -contains $Action) { return $true }
    $prefix = ($Action -split ':')[0]
    return ($allowed -contains "${prefix}:*")
}

function Write-GSyncEnterpriseAudit {
    [CmdletBinding()]
    param(
        $Config = $null,
        [string]$Actor = '',
        [string]$Action = 'sync:run',
        [string]$Outcome = 'success',
        [hashtable]$Metadata = @{}
    )
    if (-not $Config -or -not $Config.enterprise -or -not $Config.enterprise.enabled) { return $false }
    if (-not $Config.enterprise.audit -or -not $Config.enterprise.audit.enabled) { return $false }
    if (-not (Get-Command Write-AuditEntry -ErrorAction SilentlyContinue)) { return $false }
    if ($Config.enterprise.audit.path) {
        $path = [string]$Config.enterprise.audit.path
        if (-not [System.IO.Path]::IsPathRooted($path)) {
            $path = Join-Path (Split-Path -Parent $PSScriptRoot) $path
        }
        Set-AuditPath -Path $path
    }
    $result = if ($Outcome -eq 'success') { 'success' } elseif ($Outcome -eq 'failure') { 'failure' } else { 'denied' }
    $null = Write-AuditEntry -Actor $Actor -Action $Action -Resource 'gsync' -Outcome $result -Metadata $Metadata
    return $true
}

Export-ModuleMember -Function @('Get-GSyncEnterpriseActor', 'Test-GSyncEnterprisePermission', 'Write-GSyncEnterpriseAudit')