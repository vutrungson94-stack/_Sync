#Requires -Version 5.1
#Requires -Module Pester
# SupplyChain used to be imported but never called outside the self-test. This
# pins the live entry point and the artifact contract.

BeforeAll {
    $script:SyncRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
    $null = Import-Module (Join-Path $script:SyncRoot 'gsync.module.psm1') -Force -Global -DisableNameChecking -ErrorAction SilentlyContinue
}

Describe 'Supply-chain live entry point' {
    It 'writes an SBOM and a provenance record for a project' {
        $project = Join-Path $TestDrive 'project'
        New-Item -ItemType Directory -Path $project -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $project 'package.json') -Value '{"name":"demo","version":"1.0.0","dependencies":{"left-pad":"1.3.0"}}' -Encoding UTF8
        $result = Invoke-SyncSupplyChainChecks -Root $project -ToolName 'gsync' -ToolVersion '1.0.0'
        $result.Passed | Should -BeTrue
        Test-Path -LiteralPath $result.SbomPath | Should -BeTrue
        Test-Path -LiteralPath $result.ProvenancePath | Should -BeTrue
        $sbom = Get-Content -LiteralPath $result.SbomPath -Raw | ConvertFrom-Json
        $sbom.bomFormat | Should -Be 'CycloneDX'
        @($sbom.components).Count | Should -BeGreaterThan 0
    }
}
