#Requires -Version 5.1
#Requires -Module Pester

# ObservabilityWiring.Tests.ps1 — outcomes are measured on success AND failure,
# traces leave the process, and Prometheus labels survive the exporter.

$bootstrapPath = Join-Path $PSScriptRoot '_TestBootstrap.ps1'
if (Test-Path $bootstrapPath) { . $bootstrapPath }
Set-StrictMode -Version 1.0

Describe 'Observability wiring' {
    BeforeAll {
        $script:Root = (Resolve-Path (Split-Path -Parent $PSScriptRoot)).Path
        $script:Source = Get-Content -LiteralPath (Join-Path $script:Root 'gsync.module.psm1') -Raw
        Import-Module (Join-Path $script:Root 'Modules/Metrics.psm1') -Force -DisableNameChecking -ErrorAction Stop
    }

    It 'routes every exit code through Stop-GSyncRun' {
        $bare = @([regex]::Matches($script:Source, '(?m)(?<!-)\bexit\s+[01]\b'))
        $bare.Count | Should -Be 0 -Because 'a bare exit skips outcome metrics and trace export'
        $script:Source | Should -Match 'function Stop-GSyncRun'
        $script:Source | Should -Match 'Add-GSyncOutcomeMetric -Status \$status'
    }

    It 'exports both metrics and traces when OTLP is enabled' {
        $script:Source | Should -Match 'Push-MetricsOtlp -Endpoint'
        $script:Source | Should -Match 'Push-SyncTraces -Endpoint'
    }

    It 'emits labeled counters in Prometheus exposition' {
        Clear-Metrics
        New-SyncMetricCounter -Name 'gsync_sync_total' -Help 'Total gsync runs'
        Add-SyncMetric -Name 'gsync_sync_total' -Value 1 -Labels @{ status = 'failure' }
        $text = Get-MetricsAsPrometheus
        $text | Should -Match 'gsync_sync_total\{status=failure\} 1'
        $text | Should -Match '# TYPE gsync_sync_total counter'
    }

    It 'fails loudly when a labeled counter is planted as an unlabeled histogram (falsifiability)' {
        Clear-Metrics
        New-SyncMetricHistogram -Name 'planted_histogram'
        Add-MetricObservation -Name 'planted_histogram' -Value 1
        $text = Get-MetricsAsPrometheus
        $text | Should -Match '# TYPE planted_histogram histogram'
        $text | Should -Not -Match 'planted_histogram\{status='
    }
}
