#Requires -Version 5.1
#Requires -Module Pester
# Config hygiene gate.
#
# Two failures this catches:
#  1. A key in gsync.config.json that the schema does not declare - the file
#     then silently does nothing (or fails validation on another machine).
#  2. A key the schema declares that no production code ever reads - a "dead
#     config key" that documents behaviour which does not exist. `sync.*` was
#     exactly that for a while: two keys, zero readers.
#
# The second check is a ratchet: a section must be mentioned by name in
# production code (Modules/, gsync.ps1, run-tests.ps1). The falsifiability
# fixture plants an unread section and asserts the validator reports it.

Set-StrictMode -Version 1.0

BeforeAll {
    $script:SyncRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
    $script:ConfigPath = Join-Path $script:SyncRoot 'gsync.config.json'
    $script:SchemaPath = Join-Path $script:SyncRoot 'gsync.config.schema.json'

    $script:Config = Get-Content -LiteralPath $script:ConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json
    $script:Schema = Get-Content -LiteralPath $script:SchemaPath -Raw -Encoding UTF8 | ConvertFrom-Json

    # Production sources only: tests are allowed to mention keys on purpose.
    $script:ProdText = {
        param([string]$Root)
        $sb = New-Object System.Text.StringBuilder
        foreach ($dir in @('Modules', 'Plugins', 'Core', 'Providers', 'Steps')) {
            $p = Join-Path $Root $dir
            if (-not (Test-Path -LiteralPath $p -PathType Container)) { continue }
            foreach ($f in Get-ChildItem -LiteralPath $p -Recurse -File -Include *.ps1, *.psm1) {
                $null = $sb.AppendLine((Get-Content -LiteralPath $f.FullName -Raw))
            }
        }
        foreach ($f in @('gsync.ps1', 'gsync.module.psm1', 'run-tests.ps1')) {
            $p = Join-Path $Root $f
            if (Test-Path -LiteralPath $p -PathType Leaf) { $null = $sb.AppendLine((Get-Content -LiteralPath $p -Raw)) }
        }
        return $sb.ToString()
    }

    # Section names are "read" when the code mentions them as `.section` or
    # as a quoted 'section' / "section". The parameter is [object]: typing it
    # [string] stringified the schema and the scan silently found nothing.
    $script:FindDeadSections = {
        param([object]$SchemaJson, [string]$SourceText)
        $dead = New-Object System.Collections.Generic.List[string]
        foreach ($prop in $SchemaJson.properties.PSObject.Properties) {
            $name = $prop.Name
            if ($name -eq 'version' -or $name -eq 'schema' -or $name -eq 'generatedAt') { continue }
            # A section is read when the code names it: quoted ('section' or
            # "section"), as a path segment (.section) or as a key ([section]).
            # The first version concatenated the two quoted forms and therefore
            # matched nothing, which made supplyChain (read via
            # Get-ConfigValue -Path 'supplyChain') look dead.
            if ($SourceText.Contains("'" + $name + "'")) { continue }
            if ($SourceText.Contains('"' + $name + '"')) { continue }
            if ($SourceText.Contains('.' + $name)) { continue }
            if ($SourceText.Contains('[' + $name + ']')) { continue }
            # Quoted dotted path, e.g. Get-ConfigValue -Path 'eventBus.enabled':
            # the section name is followed by a dot INSIDE the quotes, so the
            # exact `'name'` / `.name` checks above miss it.
            if ($SourceText.Contains("'" + $name + ".")) { continue }
            if ($SourceText.Contains('"' + $name + ".")) { continue }
            $dead.Add($name)
        }
        return @($dead)
    }

    $script:FlatKeys = {
        param($Node, [string]$Prefix = '')
        $keys = New-Object System.Collections.Generic.List[string]
        foreach ($p in $Node.PSObject.Properties) {
            $path = if ($Prefix) { "$Prefix.$($p.Name)" } else { $p.Name }
            if ($p.Value -is [PSCustomObject]) {
                foreach ($k in @(& $script:FlatKeys $p.Value $path)) { $keys.Add($k) }
            }
            else {
                $keys.Add($path)
            }
        }
        return @($keys)
    }

    # Every dotted path the schema declares, walked recursively. The first
    # version only looked two levels deep and reported 24 legitimate keys
    # (telemetry.prometheus.port, supplyChain.policy.denyList, ...) as undeclared.
    $script:SchemaPaths = {
        param($Properties, [string]$Prefix = '')
        $out = New-Object System.Collections.Generic.List[string]
        foreach ($p in $Properties.PSObject.Properties) {
            $path = if ($Prefix) { "$Prefix.$($p.Name)" } else { $p.Name }
            $out.Add($path)
            if ($p.Value.properties) {
                foreach ($c in @(& $script:SchemaPaths $p.Value.properties $path)) { $out.Add($c) }
            }
            if ($p.Value.additionalProperties -and $p.Value.additionalProperties.properties) {
                foreach ($c in @(& $script:SchemaPaths $p.Value.additionalProperties.properties "$path.*")) { $out.Add($c) }
            }
        }
        return @($out)
    }
}

Describe 'Config hygiene (gsync.config.json vs schema vs code)' {

    It 'declares every key it uses in the schema' {
        $declared = @(& $script:SchemaPaths $script:Schema.properties)
        $unknown = @()
        foreach ($key in @(& $script:FlatKeys $script:Config)) {
            if ($declared -contains $key) { continue }
            # A key under a wildcard-declared object (repoOverrides.<path>.mode)
            # is declared by its prefix.
            $parts = $key.Split('.')
            $wildcard = $false
            for ($i = 1; $i -lt $parts.Length; $i++) {
                $prefix = (($parts[0..($i - 1)]) -join '.') + '.*'
                if ($declared -contains $prefix) { $wildcard = $true; break }
            }
            if (-not $wildcard) { $unknown += $key }
        }
        if ($unknown.Count -gt 0) { $unknown | ForEach-Object { Write-Host "UNDECLARED: $_" } }
        $unknown.Count | Should -Be 0 -Because 'an undeclared key silently does nothing'
    }

    It 'has no dead section that production code never reads' {
        $source = & $script:ProdText $script:SyncRoot
        $dead = @(& $script:FindDeadSections $script:Schema $source)
        if ($dead.Count -gt 0) { $dead | ForEach-Object { Write-Host "DEAD SECTION: $_" } }
        $dead.Count | Should -Be 0 -Because 'a config section nobody reads documents behaviour that does not exist'
    }

    It 'fails loudly on a planted unread section (falsifiability)' {
        $schema = [pscustomobject]@{
            properties = [pscustomobject]@{
                alpha = [pscustomobject]@{ type = 'object' }
                beta  = [pscustomobject]@{ type = 'object' }
            }
        }
        $source = "`$cfg.alpha.enabled"
        $dead = @(& $script:FindDeadSections $schema $source)
        $dead.Count | Should -BeGreaterThan 0
        (($dead -join ',')) | Should -Match 'beta'
    }

    It 'has no dead extension key at the plugin/step/hook seam' {
        $source = & $script:ProdText $script:SyncRoot
        $required = @(
            'plugins.enabled',
            'plugins.executeLanguagePlugins',
            'contentGate.gateTypes',
            'steps.failOnError',
            'hooks.scripts',
            'hooks.commands'
        )
        $missing = @()
        foreach ($key in $required) {
            $leaf = $key.Split('.')[-1]
            if ($source -notmatch [regex]::Escape($leaf)) { $missing += $key }
        }
        if ($missing.Count -gt 0) { $missing | ForEach-Object { Write-Host "DEAD EXTENSION KEY: $_" } }
        $missing.Count | Should -Be 0 -Because 'an extension key nobody reads documents behaviour that does not exist'
    }
}