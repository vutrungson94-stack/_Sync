#Requires -Version 5.1
#Requires -Module Pester

$bootstrapPath = Join-Path $PSScriptRoot '_TestBootstrap.ps1'
if (Test-Path $bootstrapPath) { . $bootstrapPath }
Set-StrictMode -Version 1.0

Describe 'Enterprise adapter discovery' {
    BeforeAll {
        $script:Root = (Resolve-Path (Split-Path -Parent $PSScriptRoot)).Path
        Import-Module (Join-Path $script:Root 'Enterprise/Enterprise.psm1') -Force -Global -DisableNameChecking -ErrorAction Stop
    }

    It 'discovers every shipped adapter, including licensing and RBAC' {
        $adapters = @(Get-EnterpriseAdapters)
        $adapters.Count | Should -BeGreaterOrEqual 8
        $names = @($adapters | ForEach-Object { $_.Name })
        $names | Should -Contain 'LicensingProvider.psm1'
        $names | Should -Contain 'RbacProvider.psm1'
    }

    It 'imports adapters without throwing' {
        { Import-EnterpriseAdapters } | Should -Not -Throw
    }

    It 'loads optional licensing/RBAC adapters with -IncludeOptional' {
        $script = "Import-Module '$($script:Root)/Enterprise/Enterprise.psm1' -Force -Global -DisableNameChecking -ErrorAction Stop; Import-EnterpriseAdapters -IncludeOptional; if (Get-Command Test-RbacPermission -ErrorAction SilentlyContinue) { 'ok' } else { 'missing' }"
        $out = & pwsh -NoProfile -Command $script
        $out | Should -Be 'ok'
    }

    It 'loads external adapters from -AdditionalPath' {
        $dir = Join-Path $TestDrive 'enterprise-extra'
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        @'
function Test-ExternalAdapterProbe { return $true }
Export-ModuleMember -Function @('Test-ExternalAdapterProbe')
'@ | Set-Content -LiteralPath (Join-Path $dir 'ExternalProbe.psm1') -Encoding utf8
        $script = "Import-Module '$($script:Root)/Enterprise/Enterprise.psm1' -Force -Global -DisableNameChecking -ErrorAction Stop; Import-EnterpriseAdapters -AdditionalPath @('$dir'); if (Get-Command Test-ExternalAdapterProbe -ErrorAction SilentlyContinue) { 'ok' } else { 'missing' }"
        $out = & pwsh -NoProfile -Command $script
        $out | Should -Be 'ok'
    }
}

Describe 'Multi-repo per-repo extension overrides' {
    BeforeAll {
        $script:Root = (Resolve-Path (Split-Path -Parent $PSScriptRoot)).Path
        $script:Schema = Get-Content -LiteralPath (Join-Path $script:Root 'gsync.config.schema.json') -Raw | ConvertFrom-Json
    }

    It 'declares steps and plugins in repoOverrides' {
        $props = @($script:Schema.properties.multiRepo.properties.repoOverrides.additionalProperties.properties.PSObject.Properties.Name)
        $props | Should -Contain 'steps'
        $props | Should -Contain 'plugins'
    }
}

Describe 'Tool root discovery' {
    BeforeAll {
        $script:Root = (Resolve-Path (Split-Path -Parent $PSScriptRoot)).Path
        Import-Module (Join-Path $script:Root 'gsync.module.psm1') -Force -Global -DisableNameChecking -ErrorAction SilentlyContinue
    }

    It 'returns the directory that contains gsync.ps1' {
        $root = Get-GSyncToolRoot
        Test-Path -LiteralPath (Join-Path $root 'gsync.ps1') | Should -BeTrue
    }
}

Describe 'Config-driven API routes' {
    BeforeAll {
        $script:Root = (Resolve-Path (Split-Path -Parent $PSScriptRoot)).Path
        Import-Module (Join-Path $script:Root 'Enterprise/Adapters/ApiProvider.psm1') -Force -Global -DisableNameChecking -ErrorAction Stop
    }

    BeforeEach { Clear-ApiRoutes }

    It 'imports routes from enterprise.api.routes' {
        $cfg = @{ enterprise = @{ api = @{ enabled = $true; routes = @(@{ method = 'GET'; path = '/health'; handler = 'Write-Output ok' }) } } }
        Import-ApiRoutesFromConfig -Config $cfg
        @(Get-ApiRoutes).Count | Should -Be 1
        Invoke-ApiRoute -Method 'GET' -Path '/health' | Select-Object -ExpandProperty Body | Should -Be 'ok'
    }

    It 'ignores malformed route entries' {
        $cfg = @{ enterprise = @{ api = @{ routes = @(@{ method = 'GET'; path = '/bad' }) } } }
        { Import-ApiRoutesFromConfig -Config $cfg } | Should -Not -Throw
        @(Get-ApiRoutes).Count | Should -Be 0
    }

    It 'starts a real HttpListener and serves a route' -Skip:($env:GSYNC_TEST_HTTP -ne '1') {
        $listener = New-Object System.Net.Sockets.TcpListener([System.Net.IPAddress]::Loopback, 0)
        $listener.Start()
        $port = $listener.LocalEndpoint.Port
        $listener.Stop()
        $cfg = @{ enterprise = @{ api = @{ enabled = $true; routes = @(@{ method = 'GET'; path = '/health'; handler = 'Write-Output ok' }) } } }
        $server = Start-ApiServer -Port $port -Start -Config $cfg
        try {
            $ok = $false
            for ($i = 0; $i -lt 20; $i++) {
                try {
                    $r = Invoke-WebRequest -Uri "http://127.0.0.1:$port/health" -UseBasicParsing -TimeoutSec 2
                    if ($r.Content -eq 'ok') { $ok = $true; break }
                }
                catch { Start-Sleep -Milliseconds 100 }
            }
            $ok | Should -BeTrue
        }
        finally {
            Stop-ApiServer -Server $server
        }
    }

    It 'requires bearer auth when GSYNC_API_TOKEN is set' {
        $old = $env:GSYNC_API_TOKEN
        $env:GSYNC_API_TOKEN = 'test-token'
        try {
            Test-ApiAuthorized -Authorization 'Bearer test-token' | Should -BeTrue
            Test-ApiAuthorized -Authorization 'Bearer wrong' | Should -BeFalse
            Test-ApiAuthorized -Authorization '' | Should -BeFalse
            $r = Invoke-ApiRoute -Method 'GET' -Path '/health' -RequireAuth -Authorization 'Bearer wrong'
            $r.StatusCode | Should -Be 401
            $big = Invoke-ApiRoute -Method 'GET' -Path '/health' -Body ('x' * 100) -MaxBodyBytes 10
            $big.StatusCode | Should -Be 413
            $null = Invoke-ApiRoute -Method 'GET' -Path '/health' -RateLimitPerMinute 1 -RateKey 'probe'
            $limited = Invoke-ApiRoute -Method 'GET' -Path '/health' -RateLimitPerMinute 1 -RateKey 'probe'
            $limited.StatusCode | Should -Be 429
        }
        finally {
            $env:GSYNC_API_TOKEN = $old
        }
    }
}