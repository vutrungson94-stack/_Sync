#Requires -Version 5.1
#Requires -Module Pester
# Alerting.psm1 used to export a dead event-driven API (Initialize-Alerting,
# Send-Alert, Test-Alerting, Clear-Alerting) that nothing in the live path
# ever called. After the 2026-11-16 cleanup the module ships ONE canonical
# outbound path (Send-SyncNotification) plus a best-effort HTTP transport
# (Invoke-SyncHttpPost). These tests pin both, including the config precedence
# (alerting.* > webhook.*), the status normalization, the on* gates and the
# fail-open transport.

BeforeAll {
    $script:Root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
    Import-Module (Join-Path $script:Root 'Modules/Alerting.psm1') -Force -DisableNameChecking -Scope Global -ErrorAction Stop
}

Describe 'Send-SyncNotification' {
    It 'does nothing without a config' {
        { Send-SyncNotification -Config $null -Status 'failure' -Message 'boom' } | Should -Not -Throw
    }

    It 'normalizes failure and blocked to error, success to success' {
        $script:posted = $null
        Mock Invoke-RestMethod {
            param($Uri, $Method, $Body, $Headers, $TimeoutSec)
            $script:posted = [pscustomobject]@{ Uri = $Uri; Body = $Body; Headers = $Headers }
            'ok'
        } -ModuleName Alerting
        $cfg = [pscustomobject]@{
            alerting = [pscustomobject]@{ webhookUrl = 'https://example.invalid/alerting'; onError = $true; onSuccess = $true; onRollback = $true }
        }
        Send-SyncNotification -Config $cfg -Status 'failure' -Message 'boom'
        ($script:posted.Body | ConvertFrom-Json).status | Should -Be 'error'
        Send-SyncNotification -Config $cfg -Status 'blocked' -Message 'boom'
        ($script:posted.Body | ConvertFrom-Json).status | Should -Be 'error'
        Send-SyncNotification -Config $cfg -Status 'success' -Message 'boom'
        ($script:posted.Body | ConvertFrom-Json).status | Should -Be 'success'
    }

    It 'prefers alerting.* over webhook.* and sends a Bearer token' {
        $script:posted = $null
        Mock Invoke-RestMethod {
            param($Uri, $Method, $Body, $Headers, $TimeoutSec)
            $script:posted = [pscustomobject]@{ Uri = $Uri; Body = $Body; Headers = $Headers }
            'ok'
        } -ModuleName Alerting
        $cfg = [pscustomobject]@{
            alerting = [pscustomobject]@{ webhookUrl = 'https://example.invalid/alerting'; token = 'tok123'; onError = $true }
            webhook  = [pscustomobject]@{ enabled = $true; url = 'https://example.invalid/webhook'; onFailure = $true }
        }
        Send-SyncNotification -Config $cfg -Status 'failure' -Message 'boom'
        $script:posted.Uri | Should -Be 'https://example.invalid/alerting'
        $script:posted.Headers['Authorization'] | Should -Be 'Bearer tok123'
    }

    It 'falls back to webhook.* when alerting.* is not configured' {
        $script:posted = $null
        Mock Invoke-RestMethod {
            param($Uri, $Method, $Body, $Headers, $TimeoutSec)
            $script:posted = [pscustomobject]@{ Uri = $Uri; Body = $Body; Headers = $Headers }
            'ok'
        } -ModuleName Alerting
        $cfg = [pscustomobject]@{
            webhook = [pscustomobject]@{ enabled = $true; url = 'https://example.invalid/webhook'; onFailure = $true }
        }
        Send-SyncNotification -Config $cfg -Status 'failure' -Message 'boom'
        $script:posted.Uri | Should -Be 'https://example.invalid/webhook'
    }

    It 'does not POST when the matching on* gate disables it' {
        Mock Invoke-RestMethod { 'ok' } -ModuleName Alerting
        $cfg = [pscustomobject]@{
            alerting = [pscustomobject]@{ webhookUrl = 'https://example.invalid/alerting'; onError = $false }
        }
        Send-SyncNotification -Config $cfg -Status 'failure' -Message 'boom'
        Assert-MockCalled -CommandName Invoke-RestMethod -Times 0 -ModuleName Alerting
    }

    It 'never throws when the HTTP layer fails' {
        Mock Invoke-RestMethod { throw 'network down' } -ModuleName Alerting
        $cfg = [pscustomobject]@{
            alerting = [pscustomobject]@{ webhookUrl = 'https://example.invalid/alerting'; onError = $true }
        }
        { Send-SyncNotification -Config $cfg -Status 'failure' -Message 'boom' } | Should -Not -Throw
    }
}

Describe 'Send-SyncNotification severity threshold' {
    # Regression: the first implementation compared the threshold the wrong way
    # round, so the default 'Info' threshold suppressed every error/warn.
    It 'sends an error when minSeverity is the default Info' {
        $script:posted = $null
        Mock Invoke-RestMethod {
            param($Uri, $Method, $Body, $Headers, $TimeoutSec)
            $script:posted = [pscustomobject]@{ Uri = $Uri; Body = $Body; Headers = $Headers }
            'ok'
        } -ModuleName Alerting
        $cfg = [pscustomobject]@{
            alerting = [pscustomobject]@{ webhookUrl = 'https://example.invalid/a'; onError = $true }
        }
        Send-SyncNotification -Config $cfg -Status 'failure' -Message 'boom'
        ($script:posted.Body | ConvertFrom-Json).status | Should -Be 'error'
    }

    It 'sends a success notification when onSuccess is enabled' {
        $script:posted = $null
        Mock Invoke-RestMethod {
            param($Uri, $Method, $Body, $Headers, $TimeoutSec)
            $script:posted = [pscustomobject]@{ Uri = $Uri; Body = $Body; Headers = $Headers }
            'ok'
        } -ModuleName Alerting
        $cfg = [pscustomobject]@{
            alerting = [pscustomobject]@{ webhookUrl = 'https://example.invalid/a'; onSuccess = $true }
        }
        Send-SyncNotification -Config $cfg -Status 'success' -Message 'done'
        ($script:posted.Body | ConvertFrom-Json).status | Should -Be 'success'
    }

    It 'drops an error when minSeverity is Critical' {
        $script:posted = $null
        Mock Invoke-RestMethod {
            param($Uri, $Method, $Body, $Headers, $TimeoutSec)
            $script:posted = [pscustomobject]@{ Uri = $Uri; Body = $Body }
            'ok'
        } -ModuleName Alerting
        $cfg = [pscustomobject]@{
            alerting = [pscustomobject]@{ webhookUrl = 'https://example.invalid/a'; onError = $true; minSeverity = 'Critical' }
        }
        Send-SyncNotification -Config $cfg -Status 'failure' -Message 'boom'
        $script:posted | Should -BeNullOrEmpty
    }

    It 'sends an error when minSeverity is Warn' {
        $script:posted = $null
        Mock Invoke-RestMethod {
            param($Uri, $Method, $Body, $Headers, $TimeoutSec)
            $script:posted = [pscustomobject]@{ Uri = $Uri; Body = $Body }
            'ok'
        } -ModuleName Alerting
        $cfg = [pscustomobject]@{
            alerting = [pscustomobject]@{ webhookUrl = 'https://example.invalid/a'; onError = $true; minSeverity = 'Warn' }
        }
        Send-SyncNotification -Config $cfg -Status 'failure' -Message 'boom'
        $script:posted | Should -Not -BeNullOrEmpty
    }

    It 'posts once, not twice, for a legacy alerting webhook' {
        $script:posted = $null
        Mock Invoke-RestMethod {
            param($Uri, $Method, $Body, $Headers, $TimeoutSec)
            $script:posted = [pscustomobject]@{ Uri = $Uri; Body = $Body }
            'ok'
        } -ModuleName Alerting
        $cfg = [pscustomobject]@{
            alerting = [pscustomobject]@{ webhookUrl = 'https://example.invalid/a'; onError = $true }
            webhook  = [pscustomobject]@{ enabled = $true; url = 'https://example.invalid/w'; onFailure = $true }
        }
        Send-SyncNotification -Config $cfg -Status 'failure' -Message 'boom'
        Assert-MockCalled -CommandName Invoke-RestMethod -Times 1 -ModuleName Alerting -Scope It
    }
}

Describe 'Send-SyncNotification email channel' {

    It 'does not throw when SMTP is not configured' {
        $cfg = [pscustomobject]@{
            alerting = [pscustomobject]@{
                channels = @(
                    [pscustomobject]@{ name = 'e1'; enabled = $true; type = 'email'; config = [pscustomobject]@{ recipient = 'ops@example.invalid' } }
                )
            }
        }
        { Send-SyncNotification -Config $cfg -Status 'error' -Message 'boom' } | Should -Not -Throw
    }

    It 'does not throw when the SMTP host refuses the connection' {
        # 127.0.0.1:1 is closed, so the send fails fast. The old code only
        # logged and claimed success; the new code must swallow the failure
        # without breaking the sync.
        $cfg = [pscustomobject]@{
            alerting = [pscustomobject]@{
                channels = @(
                    [pscustomobject]@{
                        name = 'e2'; enabled = $true; type = 'email'
                        config = [pscustomobject]@{ recipient = 'ops@example.invalid'; smtpHost = '127.0.0.1'; smtpPort = 1; from = 'gsync@example.invalid'; ssl = $false }
                    }
                )
            }
        }
        { Send-SyncNotification -Config $cfg -Status 'error' -Message 'boom' } | Should -Not -Throw
    }
}

Describe 'Send-SyncNotification channels' {
    # The mock captures into a GLOBAL on purpose. A mock declared with
    # -ModuleName runs with the module's session state, so `$script:` inside it
    # is the module's scope and the test file never sees it (the first version
    # of these tests read $true - the function's return value - instead of the
    # request). $global: is unambiguous, and $null means "no channel was hit".
    BeforeEach { $global:gsyncChannelUri = $null }

    It 'posts to a webhook channel' {
        Mock Invoke-SyncHttpPost {
            param($Uri, $Body, $Headers, $OkLog, $TimeoutSec)
            $global:gsyncChannelUri = $Uri
            $true
        } -ModuleName Alerting
        $cfg = [pscustomobject]@{
            alerting = [pscustomobject]@{
                channels = @(
                    [pscustomobject]@{ name = 'c1'; enabled = $true; type = 'webhook'; config = [pscustomobject]@{ url = 'https://example.invalid/ch' } }
                )
            }
        }
        Send-SyncNotification -Config $cfg -Status 'failure' -Message 'boom'
        $global:gsyncChannelUri | Should -Be 'https://example.invalid/ch'
    }

    It 'posts to a slack channel webhook' {
        Mock Invoke-SyncHttpPost {
            param($Uri, $Body, $Headers, $OkLog, $TimeoutSec)
            $global:gsyncChannelUri = $Uri
            $true
        } -ModuleName Alerting
        $cfg = [pscustomobject]@{
            alerting = [pscustomobject]@{
                channels = @(
                    [pscustomobject]@{ name = 's1'; enabled = $true; type = 'slack'; config = [pscustomobject]@{ webhookUrl = 'https://example.invalid/slack' } }
                )
            }
        }
        Send-SyncNotification -Config $cfg -Status 'failure' -Message 'boom'
        $global:gsyncChannelUri | Should -Be 'https://example.invalid/slack'
    }

    It 'posts to a teams channel webhook' {
        Mock Invoke-SyncHttpPost {
            param($Uri, $Body, $Headers, $OkLog, $TimeoutSec)
            $global:gsyncChannelUri = $Uri
            $true
        } -ModuleName Alerting
        $cfg = [pscustomobject]@{
            alerting = [pscustomobject]@{
                channels = @(
                    [pscustomobject]@{ name = 't1'; enabled = $true; type = 'teams'; config = [pscustomobject]@{ webhookUrl = 'https://example.invalid/teams' } }
                )
            }
        }
        Send-SyncNotification -Config $cfg -Status 'failure' -Message 'boom'
        $global:gsyncChannelUri | Should -Be 'https://example.invalid/teams'
    }

    It 'does not post to a disabled channel' {
        Mock Invoke-SyncHttpPost {
            param($Uri, $Body, $Headers, $OkLog, $TimeoutSec)
            $global:gsyncChannelUri = $Uri
            $true
        } -ModuleName Alerting
        $cfg = [pscustomobject]@{
            alerting = [pscustomobject]@{
                channels = @(
                    [pscustomobject]@{ name = 'c1'; enabled = $false; type = 'webhook'; config = [pscustomobject]@{ url = 'https://example.invalid/ch' } }
                )
            }
        }
        Send-SyncNotification -Config $cfg -Status 'failure' -Message 'boom'
        $global:gsyncChannelUri | Should -BeNullOrEmpty
    }
}

Describe 'Invoke-SyncHttpPost' {
    It 'returns $true on HTTP success' {
        Mock Invoke-RestMethod { 'ok' } -ModuleName Alerting
        Invoke-SyncHttpPost -Uri 'https://example.invalid/hook' -Body '{}' | Should -BeTrue
    }

    It 'returns $false on HTTP failure and does not throw' {
        Mock Invoke-RestMethod { throw 'refused' } -ModuleName Alerting
        Invoke-SyncHttpPost -Uri 'https://example.invalid/hook' -Body '{}' | Should -BeFalse
    }

    It 'returns $false for an empty URI' {
        Invoke-SyncHttpPost -Uri '' -Body '{}' | Should -BeFalse
    }
}
