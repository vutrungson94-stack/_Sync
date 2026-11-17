#Requires -Version 5.1
#Requires -Module Pester

<#
.SYNOPSIS
    OTLP traces tests for Metrics.psm1.
.DESCRIPTION
    Pins the span model (Start/End/Get/Set attribute), traceId propagation
    across parent-child spans, LIFO current-span tracking, OTLP traces body
    export (ended spans only), and Push-SyncTraces best-effort behavior.
    No test starts a real collector process: Push-SyncTraces without an
    endpoint must return $false without touching the network.
#>

$bootstrapPath = Join-Path $PSScriptRoot '_TestBootstrap.ps1'
if (Test-Path $bootstrapPath) {
    . $bootstrapPath
}

Set-StrictMode -Version 1.0

Describe 'OTLP traces' {
    BeforeAll {
        $mod = Join-Path (Split-Path $PSScriptRoot -Parent) 'Modules/Metrics.psm1'
        Import-Module $mod -Force -DisableNameChecking -ErrorAction Stop
    }

    AfterEach {
        Clear-SyncSpanState
    }

    It 'starts and ends a span with ids' {
        $span = Start-SyncSpan -Name 'gsync.fetch' -Kind client
        $span.spanId | Should -Not -BeNullOrEmpty
        $span.traceId | Should -Not -BeNullOrEmpty
        $span.parentSpanId | Should -Be ''
        $span.kind | Should -Be 'client'
        $span.startTimeUnixNano | Should -Not -BeNullOrEmpty

        $cur = Get-SyncCurrentSpan
        $cur.spanId | Should -Be $span.spanId

        $result = End-SyncSpan -SpanId $span.spanId -StatusCode 1
        $result | Should -Be $true

        Get-SyncCurrentSpan | Should -BeNullOrEmpty
    }

    It 'propagates traceId to child span' {
        $parent = Start-SyncSpan -Name 'gsync.sync'
        $child  = Start-SyncSpan -Name 'gsync.sync.push' -ParentSpanId $parent.spanId -Kind client
        $child.traceId | Should -Be $parent.traceId
        $child.parentSpanId | Should -Be $parent.spanId

        # Neither span is ended yet, so nothing exported
        $body = New-SyncOtlpTracesBody -ServiceName 'gsync'
        $body.resourceSpans[0].scopeSpans[0].spans.Count | Should -Be 0

        $null = End-SyncSpan -SpanId $child.spanId -StatusCode 1
        $null = End-SyncSpan -SpanId $parent.spanId -StatusCode 1

        $body = New-SyncOtlpTracesBody -ServiceName 'gsync'
        $body.resourceSpans[0].scopeSpans[0].spans.Count | Should -Be 2
        $childSpan = $body.resourceSpans[0].scopeSpans[0].spans | Where-Object { $_.name -eq 'gsync.sync.push' }
        $childSpan.traceId | Should -Be $parent.traceId
        $childSpan.parentSpanId | Should -Be $parent.spanId
        $childSpan.kind | Should -Be 2   # client
    }

    It 'tracks current span as LIFO stack' {
        $a = Start-SyncSpan -Name 'a'
        $b = Start-SyncSpan -Name 'b'

        (Get-SyncCurrentSpan).spanId | Should -Be $b.spanId

        $null = End-SyncSpan -SpanId $b.spanId
        (Get-SyncCurrentSpan).spanId | Should -Be $a.spanId

        $null = End-SyncSpan -SpanId $a.spanId
        Get-SyncCurrentSpan | Should -BeNullOrEmpty
    }

    It 'sets span attributes visible in OTLP body' {
        $span = Start-SyncSpan -Name 'gsync.attr'
        $null = Set-SyncSpanAttribute -SpanId $span.spanId -Key 'repo' -Value 'main'
        $null = End-SyncSpan -SpanId $span.spanId -StatusCode 1

        $body = New-SyncOtlpTracesBody -ServiceName 'gsync'
        $spanOtlp = $body.resourceSpans[0].scopeSpans[0].spans[0]
        $attr = $spanOtlp.attributes | Where-Object { $_.key -eq 'repo' }
        $attr.value.stringValue | Should -Be 'main'
    }

    It 'exports only ended spans to OTLP body' {
        Start-SyncSpan -Name 'gsync.open'
        $closed = Start-SyncSpan -Name 'gsync.closed'
        $null = End-SyncSpan -SpanId $closed.spanId -StatusCode 1

        $body = New-SyncOtlpTracesBody -ServiceName 'gsync'
        $body.resourceSpans[0].scopeSpans[0].spans.Count | Should -Be 1
        $body.resourceSpans[0].scopeSpans[0].spans[0].name | Should -Be 'gsync.closed'
        $body.resourceSpans[0].resource.attributes[0].value.stringValue | Should -Be 'gsync'
    }

    It 'Push-SyncTraces returns false when no endpoint' {
        $result = Push-SyncTraces -Endpoint ''
        $result | Should -Be $false
    }
}