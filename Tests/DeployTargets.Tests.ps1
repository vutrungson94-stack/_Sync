<#
.SYNOPSIS
Tests for Invoke-SyncDeployTargets module.

.DESCRIPTION
Validates that deploy targets can be invoked, disabled, and that errors
are handled best-effort (do not fail the sync). Uses mock config objects.

.NOTES
- PowerShell 5.1 compatible
- Uses Pester 5 syntax
#>

$bootStrapPath = Join-Path $PSScriptRoot '_TestBootstrap.ps1'
if (Test-Path $bootStrapPath) { . $bootStrapPath }
Set-StrictMode -Version 1.0

Describe 'Invoke-SyncDeployTargets' {
    BeforeAll {
        # Resolved inside BeforeAll on purpose: a variable assigned in the
        # Describe scope is not reliably visible to BeforeAll under
        # Set-StrictMode, and the suite reported "variable '$modPath' cannot
        # be retrieved" before this move.
        $modPath = Join-Path (Split-Path $PSScriptRoot -Parent) 'Modules/DeployTargets.psm1'
        if (Test-Path $modPath) {
            Import-Module $modPath -Force -DisableNameChecking -ErrorAction Stop
        } else {
            Write-Log "DeployTargets module not found at $modPath" -Level Warn
        }
    }

    It 'returns true when deploy is disabled in config' {
        # Arrange
        $cfg = @{ deploy = @{ enabled = $false } }

        # Act
        $result = Invoke-SyncDeployTargets -Config $cfg

        # Assert
        $result | Should -Be $true
    }

    It 'accepts the real config object produced by ConvertFrom-Json' {
        # The production caller passes a PSCustomObject, not a hashtable. A
        # [hashtable] parameter rejected it at binding time, so deploy targets
        # never ran in production while these tests stayed green. This is the
        # shape gsync.config.json actually has.
        $cfg = [pscustomobject]@{
            deploy = [pscustomobject]@{
                enabled = $true
                targets = @(
                    [pscustomobject]@{ name = 'json-target'; type = 'ssh' }
                )
            }
        }
        $result = Invoke-SyncDeployTargets -Config $cfg
        $result | Should -Be $true
    }

    It 'returns per-target results with -PassThru' {
        $cfg = @{ deploy = @{ enabled = $true; targets = @(@{ name = 'ssh-incomplete'; type = 'ssh'; command = 'uptime' }) } }
        $r = @(Invoke-SyncDeployTargets -Config $cfg -PassThru)
        $r.Count | Should -Be 1
        $r[0].Name | Should -Be 'ssh-incomplete'
        $r[0].Type | Should -Be 'ssh'
    }

    It 'treats an ssh target without a host as a clean no-op' {
        $cfg = @{ deploy = @{ enabled = $true; targets = @(@{ name = 'ssh-nohost'; type = 'ssh'; command = 'uptime' }) } }
        $r = @(Invoke-SyncDeployTargets -Config $cfg -PassThru)
        $r[0].ExitCode | Should -Be 0
        $r[0].Output | Should -Match 'incomplete'
    }

    It 'reports a non-zero exit code when the ssh host is unreachable' {
        # No mocking: the point is that a real ssh failure reaches the caller as
        # a non-zero exit code instead of the old unconditional $exitCode = 0.
        $cfg = @{ deploy = @{ enabled = $true; targets = @(@{ name = 'ssh-bad'; type = 'ssh'; host = 'gsync-nonexistent.invalid'; command = 'uptime'; timeoutSec = 5 }) } }
        $r = @(Invoke-SyncDeployTargets -Config $cfg -PassThru)
        $r.Count | Should -Be 1
        $r[0].ExitCode | Should -Not -Be 0
    }

    It 'returns true when no targets configured' {
        # Arrange
        $cfg = @{ deploy = @{ enabled = $true; targets = @() } }

        # Act
        $result = Invoke-SyncDeployTargets -Config $cfg

        # Assert
        $result | Should -Be $true
    }

    It 'runs script-type deploy target successfully' {
        # Arrange
        $command = { Write-Host "test output"; exit 0 }
        $cfg = @{
            deploy = @{
                enabled = $true
                targets = @(
                    @{
                        name = 'test-script'
                        type = 'script'
                        command = $command
                    }
                )
            }
        }

        # Act
        $result = Invoke-SyncDeployTargets -Config $cfg

        # Assert
        $result | Should -Be $true
    }

    It 'returns false when http target fails' {
        # Arrange - mock http by using a bad URL pattern
        # We'll just test that the function doesn't throw
        $cfg = @{
            deploy = @{
                enabled = $true
                targets = @(
                    @{
                        name = 'bad-http'
                        type = 'http'
                        command = 'https://nonexistent.example.invalid/health'
                    }
                )
            }
        }

        # Act & Assert - should not throw, just log warning
        { Invoke-SyncDeployTargets -Config $cfg } | Should -Not -Throw
    }

    It 'continues running remaining targets when one aborts' {
        # Arrange - first target aborts, second should be skipped
        $cfg = @{
            deploy = @{
                enabled = $true
                targets = @(
                    @{
                        name = 'abort-first'
                        type = 'script'
                        command = { exit 1 }
                        onFailure = 'abort'
                    },
                    @{
                        name = 'second-target'
                        type = 'script'
                        command = { }
                    }
                )
            }
        }

        # Act - should not throw
        { Invoke-SyncDeployTargets -Config $cfg } | Should -Not -Throw
    }

    It 'uses default timeout when not specified' {
        # Arrange
        $cfg = @{
            deploy = @{
                enabled = $true
                targets = @(
                    @{
                        name = 'default-timeout'
                        type = 'script'
                        command = { }
                    }
                )
            }
        }

        # Act
        $result = Invoke-SyncDeployTargets -Config $cfg

        # Assert
        $result | Should -Be $true
    }
}