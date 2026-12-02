#Requires -Version 5.1
#Requires -Module Pester

BeforeAll {
    $script:SyncRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
    Import-Module (Join-Path $script:SyncRoot 'Modules/ProcessMetrics.psm1') -Force -Global -DisableNameChecking -ErrorAction Stop
}

Describe 'Process metrics honesty' {
    It 'does not score a class with no samples as perfect' {
        $mod = Get-Module -Name 'ProcessMetrics'
        $c = & $mod { New-ProcessAdoptionClass -Class 'empty' -Total 0 }
        $c.Measured | Should -BeFalse -Because '0/0 is absence of evidence, not 100% adoption'
        [double]$c.Adoption | Should -Be 0.0
    }

    It 'measures only classes that exist in this tool' {
        $m = Get-SyncProcessMetrics -ToolRoot $script:SyncRoot
        $m.UnmeasuredCount | Should -Be 0 -Because 'every shipped class must have a denominator'
        @($m.Classes).Count | Should -BeGreaterOrEqual 3
        $names = @($m.Classes | ForEach-Object { $_.Class })
        foreach ($removed in @('fileLockDelegation', 'eventNameRegistry', 'sharedUtilsImportOwner', 'stringHashDelegation')) {
            $names | Should -Not -Contain $removed -Because "$removed measured a _Build capability that _Sync does not ship"
        }
    }
}
