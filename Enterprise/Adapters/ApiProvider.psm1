#Requires -Version 5.1
Set-StrictMode -Version 1.0

# ApiProvider.psm1 — HTTP API adapter implementing ApiContract.
#
# Registers routes in memory and exposes them via Get-ApiRoutes /
# Get-OpenApiSpec. A real server (HttpListener/Kestrel) can be wired later
# by calling Start-ApiServer with -Strict.

$script:ApiRoutes = @()

function Register-ApiRoute {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][ValidateSet('GET', 'POST', 'PUT', 'PATCH', 'DELETE')][string]$Method,
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][scriptblock]$Handler
    )
    $script:ApiRoutes += [pscustomobject]@{ Method = $Method; Path = $Path; Handler = $Handler }
}

function Get-ApiRoutes { return @($script:ApiRoutes) }

function Clear-ApiRoutes { $script:ApiRoutes = @() }

function Import-ApiRoutesFromConfig {
    [CmdletBinding()]
    param([object]$Config)
    if (-not $Config -or -not $Config.enterprise -or -not $Config.enterprise.api) { return }
    $routes = $null
    $api = $Config.enterprise.api
    $hasRoutes = $false
    if ($api -is [System.Collections.IDictionary]) { $hasRoutes = $api.Contains('routes') }
    elseif ($api) { $hasRoutes = ($api.PSObject.Properties.Name -contains 'routes') }
    if ($hasRoutes) { $routes = $api.routes }
    foreach ($entry in @($routes)) {
        if (-not $entry -or -not $entry.method -or -not $entry.path -or -not $entry.handler) { continue }
        Register-ApiRoute -Method ([string]$entry.method).ToUpperInvariant() -Path ([string]$entry.path) -Handler ([scriptblock]::Create("param(`$Body) " + [string]$entry.handler))
    }
}

function Invoke-ApiRoute {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Method,
        [Parameter(Mandatory)][string]$Path,
        $Body = $null
    )
    $route = @(Get-ApiRoutes) | Where-Object { $_.Method -eq $Method -and $_.Path -eq $Path } | Select-Object -First 1
    if (-not $route) { return $null }
    if ($route.Handler -is [scriptblock]) { return & $route.Handler $Body }
    $hostExe = if ($PSVersionTable.PSVersion.Major -ge 6) { 'pwsh' } else { 'powershell' }
    return & $hostExe -NoProfile -NonInteractive -Command ([string]$route.Handler)
}

function Start-ApiServer {
    [CmdletBinding()]
    param(
        [int]$Port = 8080,
        [string]$Bind = '127.0.0.1',
        [switch]$Strict,
        [object]$Config
    )
    if ($Config) { Import-ApiRoutesFromConfig -Config $Config }
    if ($Strict) { throw [System.NotImplementedException]::new('Start-ApiServer: wire HttpListener/Kestrel') }
    Write-Host "API server skeleton: would bind $Bind`:$Port with $(@($script:ApiRoutes).Count) route(s). No listener started."
}

function Get-OpenApiSpec {
    [CmdletBinding()]
    param([string]$Title = 'gsync enterprise API', [string]$Version = '0.1.0')
    $paths = @{}
    foreach ($r in $script:ApiRoutes) {
        if (-not $paths.ContainsKey($r.Path)) { $paths[$r.Path] = @{} }
        $paths[$r.Path][$r.Method.ToLower()] = @{ responses = @{ '200' = @{ description = 'OK' } } }
    }
    return [ordered]@{
        openapi = '3.1.0'
        info    = [ordered]@{ title = $Title; version = $Version }
        paths   = $paths
    }
}

Export-ModuleMember -Function @('Register-ApiRoute', 'Get-ApiRoutes', 'Clear-ApiRoutes', 'Import-ApiRoutesFromConfig', 'Invoke-ApiRoute', 'Start-ApiServer', 'Get-OpenApiSpec')
