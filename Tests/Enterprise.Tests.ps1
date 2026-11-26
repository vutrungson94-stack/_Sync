#Requires -Version 5.1
#Requires -Module Pester
Set-StrictMode -Version 1.0

Describe 'Enterprise skeleton' {

    BeforeAll {
        $script:SyncRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
        $script:EntPath = Join-Path $script:SyncRoot 'Enterprise/Enterprise.psm1'
        Import-Module $script:EntPath -Force -DisableNameChecking -ErrorAction Stop
    }

    It 'imports every contract' {
        foreach ($fn in @('Get-CurrentUser', 'Write-AuditEntry', 'Get-Secret', 'Get-License',
                          'Get-Role', 'Get-TenantContext', 'Register-ApiRoute')) {
            Get-Command $fn -ErrorAction SilentlyContinue | Should -Not -BeNullOrEmpty
        }
    }

    It 'auth: returns an anonymous admin by default' {
        $u = Get-CurrentUser
        $u.Id | Should -Be 'anonymous'
        $u.Roles | Should -Contain 'admin'
    }

    It 'auth: Test-Permission allows by default (skeleton)' {
        Test-Permission -Action 'sync:run' | Should -BeTrue
    }

    It 'auth: -Strict throws NotImplementedException' {
        { Test-Permission -Action 'x' -Strict } | Should -Throw -ExceptionType ([System.NotImplementedException])
    }

    It 'audit: writes and reads an entry' {
        $tmp = Join-Path $TestDrive 'audit.jsonl'
        Set-AuditPath -Path $tmp
        Write-AuditEntry -Actor 'tester' -Action 'sync:run' -Resource 'repo-a' -Outcome 'success'
        $trail = @(Get-AuditTrail)
        $trail.Count | Should -Be 1
        $trail[0].actor | Should -Be 'tester'
        $trail[0].action | Should -Be 'sync:run'
    }

    It 'audit: integrity check passes on a clean chain' {
        Test-AuditIntegrity | Should -BeTrue
    }

    It 'audit: integrity check fails on a tampered entry' {
        $tmp = Join-Path $TestDrive 'audit2.jsonl'
        Set-AuditPath -Path $tmp
        Write-AuditEntry -Actor 'a' -Action 'x' -Resource 'r'
        # Tamper the file.
        $lines = @(Get-Content -LiteralPath $tmp)
        $lines[0] = $lines[0] -replace '"outcome":"success"', '"outcome":"failure"'
        Set-Content -LiteralPath $tmp -Value $lines -Encoding utf8
        Test-AuditIntegrity | Should -BeFalse
    }

    It 'secrets: env provider reads a process variable' {
        $env:GSYNC_TEST_SECRET = 'hello-secret'
        try { (Get-Secret -Name 'GSYNC_TEST_SECRET') | Should -Be 'hello-secret' }
        finally { Remove-Item Env:GSYNC_TEST_SECRET -ErrorAction SilentlyContinue }
    }

    It 'secrets: env provider returns null for missing secret' {
        Get-Secret -Name 'GSYNC_DEFINITELY_MISSING_XYZ' | Should -BeNullOrEmpty
    }

    It 'secrets: unknown provider throws' {
        { Get-Secret -Name 'X' -Provider 'nope' } | Should -Throw
    }

    It 'licensing: community default enables every feature' {
        $lic = Get-License
        $lic.Tier | Should -Be 'community'
        Test-FeatureEnabled -Feature 'anything' | Should -BeTrue
    }

    It 'licensing: parses an enterprise key' {
        $env:GSYNC_LICENSE_KEY = 'ent-pro-20261231'
        try {
            Reset-LicenseCache
            $lic = Get-License
            $lic.Tier | Should -Be 'pro'
            $lic.ExpiresAt.Year | Should -Be 2026
        }
        finally { Remove-Item Env:GSYNC_LICENSE_KEY -ErrorAction SilentlyContinue; Reset-LicenseCache }
    }

    It 'rbac: admin has everything, viewer cannot deploy' {
        Test-RolePermission -Role 'admin' -Action 'deploy:run' | Should -BeTrue
        Test-RolePermission -Role 'viewer' -Action 'deploy:run' | Should -BeFalse
        Test-RolePermission -Role 'viewer' -Action 'config:read' | Should -BeTrue
    }

    It 'rbac: unknown role returns false' {
        Test-RolePermission -Role 'ghost' -Action 'x' | Should -BeFalse
    }

    It 'tenancy: default tenant is available' {
        (Get-TenantContext).Id | Should -Be 'default'
    }

    It 'tenancy: New-Tenant + Set-TenantContext round-trips' {
        New-Tenant -Id 'acme' -Name 'Acme Corp'
        Set-TenantContext -TenantId 'acme'
        (Get-TenantContext).Name | Should -Be 'Acme Corp'
        Set-TenantContext -TenantId 'default'
    }

    It 'tenancy: duplicate tenant throws' {
        New-Tenant -Id 'dup' 2>$null
        { New-Tenant -Id 'dup' } | Should -Throw
    }

    It 'api: registers and lists routes' {
        Clear-ApiRoutes
        Register-ApiRoute -Method 'GET' -Path '/health' -Handler { 'ok' }
        # PS 5.1 has no .Count on a single PSCustomObject; wrap explicitly.
        @(Get-ApiRoutes).Count | Should -Be 1
        @(Get-ApiRoutes)[0].Path | Should -Be '/health'
    }

    It 'api: OpenAPI spec reflects registered routes' {
        Clear-ApiRoutes
        Register-ApiRoute -Method 'GET' -Path '/health' -Handler { 'ok' }
        $spec = Get-OpenApiSpec
        $spec.openapi | Should -Be '3.1.0'
        $spec.paths.'/health'.'get' | Should -Not -BeNullOrEmpty
    }

    It 'api: Start-ApiServer is a no-op skeleton' {
        { Start-ApiServer -Port 9999 } | Should -Not -Throw
    }

    It 'adapters: FileAuditStore round-trips and verifies chain' {
        $tmp = Join-Path $TestDrive 'store.jsonl'
        Set-AuditFile -Path $tmp
        Add-AuditEntry -Actor 'u' -Action 'a' -Resource 'r'
        Add-AuditEntry -Actor 'u' -Action 'b' -Resource 'r2'
        (Read-AuditEntries).Count | Should -Be 2
        Test-AuditChain | Should -BeTrue
    }
}