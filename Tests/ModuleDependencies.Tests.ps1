#Requires -Version 5.1
#Requires -Module Pester
# ModuleDependencies.psm1 used to be untested: 243 instructions, 0% covered.
# The dependency graph is the one artefact CI trusts to fail a broken import;
# it gets the same fixture-driven tests as any gate.

Set-StrictMode -Version 1.0

BeforeAll {
    $script:Root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
    Import-Module (Join-Path $script:Root 'Modules/ModuleDependencies.psm1') -Force -DisableNameChecking -Scope Global -ErrorAction Stop
}

Describe 'ModuleDependencyMap (fixture-driven)' {
    BeforeEach {
        $script:tmp = Join-Path ([System.IO.Path]::GetTempPath()) ('gsync-deps-' + [guid]::NewGuid().ToString('N'))
        $mod = Join-Path $script:tmp 'Modules'
        New-Item -ItemType Directory -Path $mod -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $mod 'A.psm1') -Encoding UTF8 -Value @'
Import-Module (Join-Path $PSScriptRoot 'B.psm1')
'@
        Set-Content -LiteralPath (Join-Path $mod 'B.psm1') -Encoding UTF8 -Value @'
. (Join-Path $PSScriptRoot 'ModuleBootstrap.ps1') -Dependencies @('C')
'@
        Set-Content -LiteralPath (Join-Path $mod 'C.psm1') -Encoding UTF8 -Value @'
. (Join-Path $PSScriptRoot 'ModuleBootstrap.ps1') -Dependencies @('D')
'@
        Set-Content -LiteralPath (Join-Path $mod 'D.psm1') -Encoding UTF8 -Value '# no deps'
        $script:ModulesRoot = $mod
    }

    AfterEach {
        Remove-Item -LiteralPath $script:tmp -Recurse -Force -ErrorAction SilentlyContinue
    }

    It 'builds edges from Import-Module with a nested Join-Path' {
        $map = Get-ModuleDependencyMap -ModulesRoot $script:ModulesRoot
        $map['A'] | Should -Contain 'B'
    }

    It 'builds edges from dot-sourced ModuleBootstrap -Dependencies' {
        $map = Get-ModuleDependencyMap -ModulesRoot $script:ModulesRoot
        $map['B'] | Should -Contain 'C'
        $map['C'] | Should -Contain 'D'
    }

    It 'passes the validator on a clean graph' {
        $r = Test-ModuleDependencies -ModulesRoot $script:ModulesRoot
        $r.Passed | Should -BeTrue
        $r.ModuleCount | Should -Be 4
        @($r.Cycles).Count | Should -Be 0
        @($r.Missing).Count | Should -Be 0
    }

    It 'fails the validator when a dependency does not exist' {
        Set-Content -LiteralPath (Join-Path $script:ModulesRoot 'E.psm1') -Encoding UTF8 -Value @'
. (Join-Path $PSScriptRoot 'ModuleBootstrap.ps1') -Dependencies @('NoSuchModuleXYZ')
'@
        $r = Test-ModuleDependencies -ModulesRoot $script:ModulesRoot
        $r.Passed | Should -BeFalse
        ($r.Missing | ForEach-Object { $_.MissingDep }) | Should -Contain 'NoSuchModuleXYZ'
    }

    It 'fails the validator when the graph has a cycle' {
        Set-Content -LiteralPath (Join-Path $script:ModulesRoot 'X.psm1') -Encoding UTF8 -Value @'
Import-Module (Join-Path $PSScriptRoot 'Y.psm1')
'@
        Set-Content -LiteralPath (Join-Path $script:ModulesRoot 'Y.psm1') -Encoding UTF8 -Value @'
Import-Module (Join-Path $PSScriptRoot 'X.psm1')
'@
        $r = Test-ModuleDependencies -ModulesRoot $script:ModulesRoot
        $r.Passed | Should -BeFalse
        @($r.Cycles).Count | Should -BeGreaterThan 0
    }

    It 'reads dependencies from a foreach loop whose body imports' {
        Set-Content -LiteralPath (Join-Path $script:ModulesRoot 'F.psm1') -Encoding UTF8 -Value @'
foreach ($m in @('G')) {
    Import-Module (Join-Path $PSScriptRoot ($m + '.psm1'))
}
'@
        Set-Content -LiteralPath (Join-Path $script:ModulesRoot 'G.psm1') -Encoding UTF8 -Value '# no deps'
        $map = Get-ModuleDependencyMap -ModulesRoot $script:ModulesRoot
        $map['F'] | Should -Contain 'G'
    }
}
