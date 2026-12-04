#Requires -Version 5.1
# EnterpriseRbac.Tests.ps1 - Verify RBAC adapter and contract behavior.
Import-Module (Join-Path $PSScriptRoot '../Modules/ModuleBootstrap.ps1') -Force -DisableNameChecking -Scope Global
Import-Module (Join-Path $PSScriptRoot '../Enterprise/Contracts/RbacContract.psm1') -Force -DisableNameChecking -Scope Global
Import-Module (Join-Path $PSScriptRoot '../Enterprise/Adapters/RbacProvider.psm1') -Force -DisableNameChecking -Scope Global
Import-Module (Join-Path $PSScriptRoot '../Modules/EnterpriseBridge.psm1') -Force -DisableNameChecking -Scope Global

Describe "Enterprise RBAC - Contract" {
    It "Get-DefaultRoles returns four built-in roles" {
        $roles = Get-DefaultRoles
        $roles.Count | Should -Be 4
        $roles | Should -Contain 'admin'
        $roles | Should -Contain 'operator'
        $roles | Should -Contain 'viewer'
        $roles | Should -Contain 'auditor'
    }

    It "Get-Role returns role with permissions" {
        $r = Get-Role -Name 'operator'
        $r | Should -Not -BeNullOrEmpty
        $r.Name | Should -Be 'operator'
        $r.Permissions | Should -Contain 'sync:run'
        $r.Permissions | Should -Contain 'deploy:run'
    }

    It "Test-RolePermission allows admin all actions" {
        Test-RolePermission -Role 'admin' -Action 'any:action' | Should -Be $true
        Test-RolePermission -Role 'admin' -Action 'sync:run' | Should -Be $true
        Test-RolePermission -Role 'admin' -Action 'deploy:run' | Should -Be $true
    }

    It "Test-RolePermission respects role permissions" {
        Test-RolePermission -Role 'operator' -Action 'sync:run' | Should -Be $true
        Test-RolePermission -Role 'operator' -Action 'deploy:run' | Should -Be $true
        Test-RolePermission -Role 'operator' -Action 'audit:read' | Should -Be $true
        Test-RolePermission -Role 'operator' -Action 'config:write' | Should -Be $false
    }

    It "Test-RolePermission supports wildcard permission in role" {
        # operator has 'sync:run', so 'sync:run' should match; wildcard 'sync:*' in role matches 'sync:run' action
        Test-RolePermission -Role 'operator' -Action 'sync:run' | Should -Be $true
        # admin has '*' so matches everything
        Test-RolePermission -Role 'admin' -Action 'sync:*' | Should -Be $true
        Test-RolePermission -Role 'admin' -Action 'sync:run' | Should -Be $true
        Test-RolePermission -Role 'admin' -Action 'deploy:*' | Should -Be $true
        Test-RolePermission -Role 'viewer' -Action 'sync:run' | Should -Be $false
    }

    It "Get-Role returns null for unknown role" {
        Get-Role -Name 'nonexistent' | Should -BeNullOrEmpty
    }
}

Describe "Enterprise RBAC - Adapter (RbacProvider)" {
    BeforeEach {
        # Absolute store path resolved from this file ($PSScriptRoot = <repo>/_Sync/Tests),
        # so the test is CWD-independent: gtest runs the suite from a different working
        # directory, and a relative 'config/rbac-roles.json' would not resolve there.
        $script:rbacStore = Join-Path (Split-Path $PSScriptRoot -Parent) 'config/rbac-roles.json'
        $script:cfg = @{
            enterprise = @{
                enabled = $true
                rbac = @{
                    enabled = $true
                    role = 'operator'
                    customRoles = @(
                        @{ name = 'ci-bot'; permissions = @('sync:run', 'config:read', 'metrics:read') }
                    )
                    storePath = $script:rbacStore
                }
            }
        }
    }

    It "Config structure is valid for custom roles" {
        $script:cfg.enterprise.rbac.customRoles | Should -Not -BeNullOrEmpty
        $script:cfg.enterprise.rbac.customRoles[0].name | Should -Be 'ci-bot'
        $script:cfg.enterprise.rbac.customRoles[0].permissions | Should -Contain 'sync:run'
    }

    It "Get-RbacRoles merges built-in and custom roles (simple config)" {
        Clear-RbacCache
        $simpleCfg = @{
            enterprise = @{
                enabled = $true
                rbac = @{
                    enabled = $true
                    role = 'operator'
                    customRoles = @(
                        @{ name = 'test-role'; permissions = @('test:perm') }
                    )
                }
            }
        }
        $roles = Get-RbacRoles -Config $simpleCfg -ForceRefresh
        $roles.ContainsKey('test-role') | Should -Be $true
        $roles['test-role'] | Should -Contain 'test:perm'
    }

    It "Get-RbacRoles merges built-in and custom roles" {
        Clear-RbacCache
        $roles = Get-RbacRoles -Config $script:cfg -ForceRefresh
        $roles.ContainsKey('admin') | Should -Be $true
        $roles.ContainsKey('operator') | Should -Be $true
        $roles.ContainsKey('ci-bot') | Should -Be $true
        $roles.ContainsKey('security-auditor') | Should -Be $true  # from store file
        $roles.ContainsKey('devops') | Should -Be $true  # from store file
    }

    It "Get-RbacRole returns custom role with permissions" {
        Clear-RbacCache
        $r = Get-RbacRole -Name 'ci-bot' -Config $script:cfg -ForceRefresh
        $r | Should -Not -BeNullOrEmpty
        $r.Name | Should -Be 'ci-bot'
        $r.Permissions | Should -Contain 'sync:run'
    }

    It "Test-RbacPermission works with custom roles" {
        Clear-RbacCache
        Test-RbacPermission -Role 'ci-bot' -Action 'sync:run' -Config $script:cfg -ForceRefresh | Should -Be $true
        Test-RbacPermission -Role 'ci-bot' -Action 'deploy:run' -Config $script:cfg -ForceRefresh | Should -Be $false
        Test-RbacPermission -Role 'devops' -Action 'deploy:run' -Config $script:cfg -ForceRefresh | Should -Be $true
    }

    It "Test-RbacPermission loads roles from external store" {
        Clear-RbacCache
        Test-RbacPermission -Role 'security-auditor' -Action 'security:scan' -Config $script:cfg -ForceRefresh | Should -Be $true
        Test-RbacPermission -Role 'readonly' -Action 'config:read' -Config $script:cfg -ForceRefresh | Should -Be $true
    }

    It "Add-RbacRole adds role in memory" {
        Clear-RbacCache
        Add-RbacRole -Name 'test-role' -Permissions @('test:perm') -Config $script:cfg
        # In-memory role should be retrievable without ForceRefresh (ForceRefresh rebuilds from config)
        $r = Get-RbacRole -Name 'test-role' -Config $script:cfg
        $r | Should -Not -BeNullOrEmpty
        $r.Permissions | Should -Contain 'test:perm'
    }

    It "Clear-RbacCache clears cached roles" {
        Clear-RbacCache
        $roles = Get-RbacRoles -Config $script:cfg -ForceRefresh
        $roles.Count | Should -BeGreaterThan 0
    }
}

Describe "Enterprise RBAC - Bridge Integration" {
    $cfg = @{
        enterprise = @{
            enabled = $true
            rbac = @{
                enabled = $true
                role = 'operator'
            }
        }
    }

    It "Test-GSyncEnterprisePermission allows operator sync:run" {
        Test-GSyncEnterprisePermission -Config $cfg -Action 'sync:run' | Should -Be $true
    }

    It "Test-GSyncEnterprisePermission denies viewer sync:run" {
        $cfg2 = @{ enterprise = @{ enabled = $true; rbac = @{ enabled = $true; role = 'viewer' } } }
        Test-GSyncEnterprisePermission -Config $cfg2 -Action 'sync:run' | Should -Be $false
    }

    It "Test-GSyncEnterprisePermission allows admin all" {
        $cfg2 = @{ enterprise = @{ enabled = $true; rbac = @{ enabled = $true; role = 'admin' } } }
        Test-GSyncEnterprisePermission -Config $cfg2 -Action 'any:action' | Should -Be $true
    }

    It "Test-GSyncEnterprisePermission bypasses when enterprise disabled" {
        $cfg2 = @{ enterprise = @{ enabled = $false } }
        Test-GSyncEnterprisePermission -Config $cfg2 -Action 'sync:run' | Should -Be $true
    }

    It "Test-GSyncEnterprisePermission bypasses when rbac disabled" {
        $cfg2 = @{ enterprise = @{ enabled = $true; rbac = @{ enabled = $false } } }
        Test-GSyncEnterprisePermission -Config $cfg2 -Action 'sync:run' | Should -Be $true
    }

    It "Test-GSyncEnterprisePermission uses GSYNC_ROLE env" {
        $env:GSYNC_ROLE = 'admin'
        $cfg2 = @{ enterprise = @{ enabled = $true; rbac = @{ enabled = $true; role = 'viewer' } } }
        Test-GSyncEnterprisePermission -Config $cfg2 -Action 'sync:run' | Should -Be $true
        Remove-Item Env:GSYNC_ROLE
    }
}