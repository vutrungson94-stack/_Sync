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
        [switch]$Start,
        [object]$Config
    )
    if ($Config) { Import-ApiRoutesFromConfig -Config $Config }
    if ($Strict) { throw [System.NotImplementedException]::new('Start-ApiServer: use -Start to start the HttpListener') }
    if (-not $Start) {
        Write-Host "API server skeleton: would bind $Bind`:$Port with $(@($script:ApiRoutes).Count) route(s). Use -Start to start."
        return
    }

    $prefix = "http://$Bind`:$Port/"
    $stopFile = Join-Path ([System.IO.Path]::GetTempPath()) ("gsync-api-stop-" + [guid]::NewGuid().ToString('N'))
    $modulePath = Join-Path (Split-Path -Parent (Split-Path -Parent $PSScriptRoot)) 'Enterprise/Adapters/ApiProvider.psm1'
    $configJson = ''
    if ($Config) { $configJson = [string]($Config | ConvertTo-Json -Depth 8) }
    $job = Start-Job -ScriptBlock {
        param($Prefix, $ModulePath, $StopFile, $ConfigJson)
        Import-Module $ModulePath -Force -DisableNameChecking -ErrorAction Stop
        if ($ConfigJson) { Import-ApiRoutesFromConfig -Config ($ConfigJson | ConvertFrom-Json) }
        $listener = New-Object System.Net.HttpListener
        $listener.Prefixes.Add($Prefix)
        try { $listener.Start() }
        catch { Write-Output ("ERROR: " + $_.Exception.Message); exit 1 }
        Write-Output 'READY'
        while (-not (Test-Path -LiteralPath $StopFile)) {
            $ctx = $listener.GetContext()
            $body = New-Object System.IO.StreamReader($ctx.Request.InputStream).ReadToEnd()
            $result = Invoke-ApiRoute -Method $ctx.Request.HttpMethod -Path $ctx.Request.Url.AbsolutePath -Body $body
            $text = if ($null -eq $result) { 'not found' } else { [string]$result }
            $bytes = [System.Text.Encoding]::UTF8.GetBytes($text)
            $ctx.Response.ContentType = 'text/plain'
            $ctx.Response.OutputStream.Write($bytes, 0, $bytes.Length)
            $ctx.Response.Close()
        }
        $listener.Stop()
    } -ArgumentList $prefix, $modulePath, $stopFile, $configJson

    $ready = $false
    for ($i = 0; $i -lt 30; $i++) {
        Start-Sleep -Milliseconds 100
        $out = Receive-Job -Job $job -Keep 2>$null
        if ($out -contains 'READY') { $ready = $true; break }
        if ($out -match 'ERROR:') { break }
    }
    if (-not $ready) {
        Stop-Job -Job $job -ErrorAction SilentlyContinue
        Remove-Job -Job $job -Force -ErrorAction SilentlyContinue
        throw [System.InvalidOperationException]::new('Start-ApiServer: listener did not become ready')
    }

    return [pscustomobject]@{ Job = $job; StopFile = $stopFile; Prefix = $prefix }
}

function Stop-ApiServer {
    [CmdletBinding()]
    param([Parameter(Mandatory)][object]$Server)
    if ($Server.Prefix) {
        try { $null = Invoke-WebRequest -Uri $Server.Prefix -UseBasicParsing -TimeoutSec 2 -ErrorAction SilentlyContinue } catch { }
    }
    if ($Server.StopFile) { New-Item -ItemType File -Path $Server.StopFile -Force | Out-Null }
    if ($Server.Job) {
        Wait-Job -Job $Server.Job -Timeout 5 | Out-Null
        Stop-Job -Job $Server.Job -ErrorAction SilentlyContinue
        Remove-Job -Job $Server.Job -Force -ErrorAction SilentlyContinue
    }
    if ($Server.StopFile) { Remove-Item -LiteralPath $Server.StopFile -Force -ErrorAction SilentlyContinue }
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

Export-ModuleMember -Function @('Register-ApiRoute', 'Get-ApiRoutes', 'Clear-ApiRoutes', 'Import-ApiRoutesFromConfig', 'Invoke-ApiRoute', 'Start-ApiServer', 'Stop-ApiServer', 'Get-OpenApiSpec')
