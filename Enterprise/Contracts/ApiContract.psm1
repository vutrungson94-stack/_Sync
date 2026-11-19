#Requires -Version 5.1
Set-StrictMode -Version 1.0

# ApiContract.psm1 — HTTP API surface skeleton.
#
# CONTRACT:
#   Register-ApiRoute   -> void  (method, path, handler)
#   Get-ApiRoutes       -> object[] ({ Method; Path; Handler })
#   Start-ApiServer     -> void  (port, bind)  [stub: logs only]
#   Get-OpenApiSpec     -> hashtable (minimal OpenAPI 3.1 document)
#
# Skeleton keeps routes in memory and exposes them; a real server (Kestrel,
# HttpListener, or a Node sidecar) can be wired later without changing the
# registration contract.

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

function Start-ApiServer {
    [CmdletBinding()]
    param(
        [int]$Port = 8080,
        [string]$Bind = '127.0.0.1',
        [switch]$Strict
    )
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

Export-ModuleMember -Function @('Register-ApiRoute', 'Get-ApiRoutes', 'Clear-ApiRoutes', 'Start-ApiServer', 'Get-OpenApiSpec')