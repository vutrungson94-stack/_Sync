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

function Test-ApiConstantTimeEquals {
    [CmdletBinding()]
    [OutputType([bool])]
    param([string]$Left, [string]$Right)
    $a = [System.Text.Encoding]::UTF8.GetBytes([string]$Left)
    $b = [System.Text.Encoding]::UTF8.GetBytes([string]$Right)
    $max = [Math]::Max($a.Length, $b.Length)
    $diff = $a.Length -bxor $b.Length
    for ($i = 0; $i -lt $max; $i++) {
        $x = if ($i -lt $a.Length) { $a[$i] } else { 0 }
        $y = if ($i -lt $b.Length) { $b[$i] } else { 0 }
        $diff = $diff -bor ($x -bxor $y)
    }
    return $diff -eq 0
}

function Test-ApiAuthorized {
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [string]$Authorization,
        [string]$TokenEnv = 'GSYNC_API_TOKEN'
    )
    $expected = [string][Environment]::GetEnvironmentVariable($TokenEnv)
    if ([string]::IsNullOrWhiteSpace($expected)) { return $false }
    if ([string]::IsNullOrWhiteSpace($Authorization)) { return $false }
    $provided = ''
    if ($Authorization -match '^Bearer\s+(.+)$') { $provided = $Matches[1].Trim() }
    if ([string]::IsNullOrWhiteSpace($provided)) { return $false }
    return (Test-ApiConstantTimeEquals -Left $provided -Right $expected)
}

$script:ApiRateBuckets = @{}

function Test-ApiRateLimit {
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory)][string]$Key,
        [int]$Limit = 60,
        [int]$WindowSec = 60
    )
    if ($Limit -le 0) { return $true }
    $now = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
    $bucket = [math]::Floor($now / $WindowSec)
    $mapKey = "$Key|$bucket"
    if (-not $script:ApiRateBuckets.ContainsKey($mapKey)) { $script:ApiRateBuckets[$mapKey] = 0 }
    $script:ApiRateBuckets[$mapKey] = [int]$script:ApiRateBuckets[$mapKey] + 1
    if ($script:ApiRateBuckets.Count -gt 4096) {
        foreach ($k in @($script:ApiRateBuckets.Keys)) {
            $parts = [string]$k -split '\|'
            if ($parts.Count -eq 2 -and [long]$parts[1] -lt ($bucket - 2)) { $script:ApiRateBuckets.Remove($k) }
        }
    }
    return ([int]$script:ApiRateBuckets[$mapKey] -le $Limit)
}

function Invoke-ApiRoute {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Method,
        [Parameter(Mandatory)][string]$Path,
        $Body = $null,
        [string]$Authorization = '',
        [switch]$RequireAuth,
        [string]$TokenEnv = 'GSYNC_API_TOKEN',
        [int]$MaxBodyBytes = 1048576,
        [int]$RateLimitPerMinute = 0,
        [string]$RateKey = ''
    )
    if ($RequireAuth -and -not (Test-ApiAuthorized -Authorization $Authorization -TokenEnv $TokenEnv)) {
        return [pscustomobject]@{ StatusCode = 401; Body = 'unauthorized' }
    }
    $bodyText = if ($null -eq $Body) { '' } else { [string]$Body }
    if ($MaxBodyBytes -gt 0 -and [System.Text.Encoding]::UTF8.GetByteCount($bodyText) -gt $MaxBodyBytes) {
        return [pscustomobject]@{ StatusCode = 413; Body = 'payload too large' }
    }
    if ($RateLimitPerMinute -gt 0 -and $RateKey -and -not (Test-ApiRateLimit -Key $RateKey -Limit $RateLimitPerMinute)) {
        return [pscustomobject]@{ StatusCode = 429; Body = 'too many requests' }
    }
    $route = @(Get-ApiRoutes) | Where-Object { $_.Method -eq $Method -and $_.Path -eq $Path } | Select-Object -First 1
    if (-not $route) { return [pscustomobject]@{ StatusCode = 404; Body = 'not found' } }
    if ($route.Handler -is [scriptblock]) { $result = & $route.Handler $bodyText }
    else {
        $hostExe = if ($PSVersionTable.PSVersion.Major -ge 6) { 'pwsh' } else { 'powershell' }
        $result = & $hostExe -NoProfile -NonInteractive -Command ([string]$route.Handler)
    }
    return [pscustomobject]@{ StatusCode = 200; Body = $result }
}

function Start-ApiServer {
    [CmdletBinding()]
    param(
        [int]$Port = 8080,
        [string]$Bind = '127.0.0.1',
        [switch]$Strict,
        [switch]$Start,
        [switch]$RequireAuth,
        [int]$MaxBodyBytes = 1048576,
        [int]$RateLimitPerMinute = 0,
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
        param($Prefix, $ModulePath, $StopFile, $ConfigJson, $RequireAuth, $MaxBodyBytes, $RateLimitPerMinute)
        Import-Module $ModulePath -Force -DisableNameChecking -ErrorAction Stop
        if ($ConfigJson) { Import-ApiRoutesFromConfig -Config ($ConfigJson | ConvertFrom-Json) }
        $listener = New-Object System.Net.HttpListener
        $listener.Prefixes.Add($Prefix)
        try { $listener.Start() }
        catch { Write-Output ("ERROR: " + $_.Exception.Message); exit 1 }
        Write-Output 'READY'
        while (-not (Test-Path -LiteralPath $StopFile)) {
            $ctx = $listener.GetContext()
            $auth = [string]$ctx.Request.Headers['Authorization']
            $rateKey = [string]$ctx.Request.RemoteEndPoint.Address
            if ($MaxBodyBytes -gt 0 -and $ctx.Request.ContentLength64 -gt $MaxBodyBytes) {
                $bytes = [System.Text.Encoding]::UTF8.GetBytes('payload too large')
                $ctx.Response.StatusCode = 413
                $ctx.Response.ContentType = 'text/plain'
                $ctx.Response.Headers['Cache-Control'] = 'no-store'
                $ctx.Response.OutputStream.Write($bytes, 0, $bytes.Length)
                $ctx.Response.Close()
                continue
            }
            $body = New-Object System.IO.StreamReader($ctx.Request.InputStream).ReadToEnd()
            $result = Invoke-ApiRoute -Method $ctx.Request.HttpMethod -Path $ctx.Request.Url.AbsolutePath -Body $body -Authorization $auth -RequireAuth:$RequireAuth -MaxBodyBytes $MaxBodyBytes -RateLimitPerMinute $RateLimitPerMinute -RateKey $rateKey
            $status = 200
            $text = 'not found'
            if ($result -is [pscustomobject] -and ($result.PSObject.Properties.Name -contains 'StatusCode')) {
                $status = [int]$result.StatusCode
                $text = if ($null -eq $result.Body) { '' } else { [string]$result.Body }
            }
            elseif ($null -ne $result) { $text = [string]$result }
            $bytes = [System.Text.Encoding]::UTF8.GetBytes($text)
            $ctx.Response.StatusCode = $status
            $ctx.Response.ContentType = 'text/plain'
            $ctx.Response.Headers['Cache-Control'] = 'no-store'
            $ctx.Response.OutputStream.Write($bytes, 0, $bytes.Length)
            $ctx.Response.Close()
        }
        $listener.Stop()
    } -ArgumentList $prefix, $modulePath, $stopFile, $configJson, [bool]$RequireAuth, [int]$MaxBodyBytes, [int]$RateLimitPerMinute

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

Export-ModuleMember -Function @('Register-ApiRoute', 'Get-ApiRoutes', 'Clear-ApiRoutes', 'Import-ApiRoutesFromConfig', 'Invoke-ApiRoute', 'Test-ApiAuthorized', 'Test-ApiConstantTimeEquals', 'Test-ApiRateLimit', 'Start-ApiServer', 'Stop-ApiServer', 'Get-OpenApiSpec')
