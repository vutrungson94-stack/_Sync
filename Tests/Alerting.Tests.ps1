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
