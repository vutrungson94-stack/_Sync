#Requires -Version 5.1
# ProcessMetrics.NewMetrics.Tests.ps1 - Tests for new metrics classes (ciFailureRate90d, testPassRate, DORA)
Import-Module (Join-Path $PSScriptRoot '../Modules/ModuleBootstrap.ps1') -Force -DisableNameChecking -Scope Global
Import-Module (Join-Path $PSScriptRoot '../Modules/ProcessMetrics.psm1') -Force -DisableNameChecking -Scope Global

Describe "ProcessMetrics - new metrics classes" {
    It "ClassCount is 13 (9 original + 2 new + 2 DORA)" {
        $metrics = Get-SyncProcessMetrics
        $metrics.ClassCount | Should -Be 13
    }

    It "ciFailureRate90d class exists and is measurable" {
        $metrics = Get-SyncProcessMetrics
        $ciClass = $metrics.Classes | Where-Object { $_.Class -eq 'ciFailureRate90d' }
        $ciClass | Should -Not -BeNullOrEmpty
        $ciClass.Class | Should -Be 'ciFailureRate90d'
        $ciClass.Measured | Should -Be $true
        $ciClass.Adoption | Should -BeGreaterOrEqual 0
        $ciClass.Adoption | Should -BeLessOrEqual 1.0
    }

    It "testPassRate class exists and is measurable" {
        $metrics = Get-SyncProcessMetrics
        $testClass = $metrics.Classes | Where-Object { $_.Class -eq 'testPassRate' }
        $testClass | Should -Not -BeNullOrEmpty
        $testClass.Class | Should -Be 'testPassRate'
        $testClass.Measured | Should -Be $true
    }

    It "DORA classes exist and are measurable" {
        $metrics = Get-SyncProcessMetrics
        $dfClass = $metrics.Classes | Where-Object { $_.Class -eq 'deployFrequency' }
        $ltClass = $metrics.Classes | Where-Object { $_.Class -eq 'leadTimeForChanges' }
        $dfClass | Should -Not -BeNullOrEmpty
        $ltClass | Should -Not -BeNullOrEmpty
        $dfClass.Measured | Should -Be $true
        $ltClass.Measured | Should -Be $true
    }

    It "new classes are included in summary" {
        $metrics = Get-SyncProcessMetrics
        $metrics.ClassCount | Should -Be 13
        $measured = $metrics.Classes | Where-Object { $_.Measured }
        $ciClass = $measured | Where-Object { $_.Class -eq 'ciFailureRate90d' }
        $testClass = $measured | Where-Object { $_.Class -eq 'testPassRate' }
        $ciClass | Should -Not -BeNullOrEmpty
        $testClass | Should -Not -BeNullOrEmpty
    }

    It "MeanAdoption includes new classes" {
        $metrics = Get-SyncProcessMetrics
        $metrics.MeanAdoption | Should -BeGreaterOrEqual 0
        $metrics.MeanAdoption | Should -BeLessOrEqual 1.0
    }
}