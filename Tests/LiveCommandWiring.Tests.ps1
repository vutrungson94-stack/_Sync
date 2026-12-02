#Requires -Version 5.1
#Requires -Module Pester
# Live command wiring gate.
#
# Reachability.Tests proves every Modules/*.psm1 is imported. That is not the
# same question: gsync.module.psm1 can call a function that IS defined in a
# module which is NOT imported, and every static gate stays green while the
# first real sync throws CommandNotFoundException. That is exactly how the
# Invoke-SyncDeployTargets call survived with no module behind it.
#
# This gate asks the other question: for every gsync function that the module
# source invokes, is that command actually resolvable in the loaded session?
# The falsifiability fixture plants a function defined in an unimported module
# and asserts the validator reports it, so the gate fails when it should.

Set-StrictMode -Version 1.0

BeforeAll {
    $script:SyncRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
    $script:ModulePath = Join-Path $script:SyncRoot 'gsync.module.psm1'

    # Build the "defined somewhere in Modules/" map from source, not from the
    # loaded session: a module that is not imported still defines the function.
    $script:DefinedMap = {
        param([string]$ModulesDir)
        $map = @{}
        if (-not (Test-Path -LiteralPath $ModulesDir -PathType Container)) { return $map }
        foreach ($file in Get-ChildItem -LiteralPath $ModulesDir -Filter '*.psm1' -File) {
            $text = Get-Content -LiteralPath $file.FullName -Raw
            foreach ($m in [regex]::Matches($text, '(?m)^\s*function\s+([A-Za-z][\w-]+)')) {
                $map[$m.Groups[1].Value] = $file.Name
            }
        }
        return $map
    }

    # The validator under test. It is deliberately pure: source in, missing list
    # out, so the falsifiability fixture can reuse the same logic.
    $script:FindMissingCommands = {
        param([string]$Source, [hashtable]$Defined)
        # Strip comments before scanning. A command name that appears only in a
        # comment (e.g. the locale-key map at the top of gsync.module.psm1:
        #   #   gsync.metric.hookExecutionRate -> ProcessMetrics/Get-SyncProcessMetrics)
        # is documentation, not an invocation, and charging it as a missing
        # import is a false positive that turns the gate red on a doc edit.
        # Block comments first, then line comments. This mirrors the
        # comment-aware scan in Modules/ProcessMetrics.psm1.
        $Source = [regex]::Replace($Source, '(?s)<#.*?#>', ' ')
        $Source = [regex]::Replace($Source, '(?m)#.*$', ' ')
        $missing = New-Object System.Collections.Generic.List[string]
        foreach ($m in [regex]::Matches($Source, '\b[A-Z][a-z]+-[A-Z][A-Za-z0-9]+\b')) {
            $name = $m.Value
            if ($name -eq 'Export-ModuleMember') { continue }
            if (-not $Defined.ContainsKey($name)) { continue }
            if (Get-Command $name -ErrorAction SilentlyContinue) { continue }
            $missing.Add("$name (defined in $($Defined[$name]))")
        }
        return @($missing)
    }
}

Describe 'Live command wiring (every called gsync command is importable)' {

    BeforeAll {
        Import-Module (Join-Path $script:SyncRoot 'gsync.module.psm1') -Force -DisableNameChecking -ErrorAction Stop
        $script:ModuleSource = Get-Content -LiteralPath $script:ModulePath -Raw
        $script:Defined = & $script:DefinedMap (Join-Path $script:SyncRoot 'Modules')
    }

    It 'found gsync functions in Modules/ to check against' {
        $script:Defined.Count | Should -BeGreaterThan 5
    }

    It 'resolves every gsync command that gsync.module.psm1 invokes' {
        $missing = @(& $script:FindMissingCommands $script:ModuleSource $script:Defined)
        if ($missing.Count -gt 0) { $missing | ForEach-Object { Write-Host "MISSING: $_" } }
        $missing.Count | Should -Be 0 -Because 'a called command that is not imported is a runtime CommandNotFoundException'
    }

    It 'fails loudly on a command defined in an unimported module (falsifiability)' {
        $planted = @{
            'Invoke-SyncGhostTarget' = 'Ghosts.psm1'
        }
        $source = "function Start-GSync {`n    Invoke-SyncGhostTarget -Config @{} `n}"
        $missing = @(& $script:FindMissingCommands $source $planted)
        $missing.Count | Should -BeGreaterThan 0
        (($missing -join "`n")) | Should -Match 'Invoke-SyncGhostTarget'
    }

    It 'ignores commands that are not defined by our modules' {
        $source = "function Start-GSync {`n    Write-Log 'x' -Level Info `n    Invoke-RestMethod -Uri 'https://example.invalid' `n}"
        $missing = @(& $script:FindMissingCommands $source $script:Defined)
        $missing.Count | Should -Be 0 -Because 'built-in cmdlets are not our functions'
    }
}