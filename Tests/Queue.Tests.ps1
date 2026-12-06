#Requires -Version 5.1
#Requires -Module Pester

$bootstrapPath = Join-Path $PSScriptRoot '_TestBootstrap.ps1'
if (Test-Path $bootstrapPath) { . $bootstrapPath }
Set-StrictMode -Version 1.0

Describe 'File-backed sync queue' {
    BeforeAll {
        $script:Root = (Resolve-Path (Split-Path -Parent $PSScriptRoot)).Path
        Import-Module (Join-Path $script:Root 'Enterprise/Adapters/QueueProvider.psm1') -Force -Global -DisableNameChecking -ErrorAction Stop
        $script:Queue = Join-Path $TestDrive 'queue.json'
    }

    BeforeEach { Remove-Item -LiteralPath $script:Queue -Force -ErrorAction SilentlyContinue; New-SyncQueue -Path $script:Queue }

    It 'adds and reads jobs' {
        $job = Add-SyncQueueJob -Path $script:Queue -Name 'build' -Payload @{ target = 'x' }
        $jobs = @(Get-SyncQueueJobs -Path $script:Queue)
        $jobs.Count | Should -Be 1
        $jobs[0].Name | Should -Be 'build'
        $jobs[0].Payload.target | Should -Be 'x'
    }

    It 'runs pending jobs through the handler' {
        Add-SyncQueueJob -Path $script:Queue -Name 'build' | Out-Null
        $script:seen = @()
        $results = @(Invoke-SyncQueue -Path $script:Queue -Handler { param($Job) $script:seen += $Job.Name; 'ok' })
        $results[0].Status | Should -Be 'completed'
        $script:seen | Should -Contain 'build'
    }

    It 'records handler failures without throwing' {
        Add-SyncQueueJob -Path $script:Queue -Name 'bad' | Out-Null
        $results = @(Invoke-SyncQueue -Path $script:Queue -Handler { throw 'boom' })
        $results[0].Status | Should -Be 'failed'
        $results[0].Error | Should -Match 'boom'
    }

    It 'removes a job by id' {
        $job = Add-SyncQueueJob -Path $script:Queue -Name 'x'
        Remove-SyncQueueJob -Path $script:Queue -Id $job.Id
        @(Get-SyncQueueJobs -Path $script:Queue).Count | Should -Be 0
    }
}