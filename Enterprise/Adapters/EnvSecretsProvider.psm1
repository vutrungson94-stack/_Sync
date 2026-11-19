#Requires -Version 5.1
Set-StrictMode -Version 1.0

# EnvSecretsProvider.psm1 — secrets from process/user/machine environment.
# Real, usable today. Reads $env:NAME, then user-level, then machine-level.

function Get-EnvSecret {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Name)
    $v = [System.Environment]::GetEnvironmentVariable($Name, 'Process')
    if ($v) { return $v }
    $v = [System.Environment]::GetEnvironmentVariable($Name, 'User')
    if ($v) { return $v }
    $v = [System.Environment]::GetEnvironmentVariable($Name, 'Machine')
    if ($v) { return $v }
    return $null
}

function Set-EnvSecret {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory)][string]$Value,
        [ValidateSet('Process', 'User', 'Machine')][string]$Scope = 'Process'
    )
    [System.Environment]::SetEnvironmentVariable($Name, $Value, $Scope)
}

function Test-EnvSecret {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Name)
    return ($null -ne (Get-EnvSecret -Name $Name))
}

Export-ModuleMember -Function @('Get-EnvSecret', 'Set-EnvSecret', 'Test-EnvSecret')