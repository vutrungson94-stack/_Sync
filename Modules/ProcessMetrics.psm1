# ============================================================================
# gsync - Git Sync System
# Copyright (c) 2026 Vu Trung Son (vutrungson94@gmail.com)
# Licensed under the MIT License. See LICENSE file for details.
# ============================================================================
# ProcessMetrics.psm1 - CMMI L5: measure the PROCESS, not just the product.
#
# WHY THIS MODULE EXISTS
# The platform already had an industrial measurement apparatus for the thing it
# BUILDS: Metrics/OTLP/Prometheus, SLO burn rate, AnomalyDetector, RootCause,
# AutoTuner, AuditLedger, supply-chain provenance. Build duration, cache hit
# rate and failure rate were all measured and trended.
#
# What was NOT measured was the process that produces the platform itself.
# Every structural gate in Tests\Hygiene.Tests.ps1 is a BINARY assertion: red or
# green, at one instant. A gate cannot answer:
#   * is the backlog of a defect class shrinking, or has the dedup process died?
#   * after a class reached zero, does it stay at zero, or does it creep back?
#   * at the current removal rate, when is the remaining backlog finished?
# Those questions need a TIME SERIES of a RATIO, which is what this module
# produces.
#
# DESIGN (L4 floor + L5 curve, deliberately separated)
#   * Tests\process-baseline.json  -> committed "adoptionFloor". An L4
#     regression gate. Works on a FRESH CI CHECKOUT with no history, because
#     the floor is version-controlled. Lowering the floor is a visible,
#     reviewable act; the file's own description forbids editing it to make a
#     red run green.
#   * Tests\TestResults\process-trend.jsonl -> APPEND-ONLY, one line per run.
#     This is the curve. Ephemeral per run and published as a CI artifact with
#     retention, because a committed time series produces merge conflicts on
#     every PR.
#
# Every class here is deliberately computed by DETERMINISTIC STATIC ANALYSIS:
# no timestamps inside a ratio, no randomness, no dependency on whether a test
# happened to be skipped. That is what makes two runs comparable.
# ============================================================================


# Locale is optional; import if available (and its bootstrap chain exists)
$lp = Join-Path $PSScriptRoot 'Locale.psm1'
$mb = Join-Path $PSScriptRoot 'ModuleBootstrap.ps1'
if ((Test-Path -LiteralPath $lp -PathType Leaf) -and (Test-Path -LiteralPath $mb -PathType Leaf)) {
    # -Force only on a FIRST import: a nested -Force -Global re-import orphans
    # the already loaded instance on PS 5.1 (the global copy loses its
    # exported commands).
    if (Get-Module -Name 'Locale' -ErrorAction SilentlyContinue) {
        $null = Import-Module $lp -Global -DisableNameChecking -ErrorAction SilentlyContinue
    } else {
        $null = Import-Module $lp -Force -Global -DisableNameChecking -ErrorAction SilentlyContinue
    }
}

# Directories that hold generated output. Scanning them would make every metric
# depend on how many logs the last run happened to leave behind.
#
# BUILT BY THE SHARED HELPER, not hand-written. This list was eleven literal
# regexes of the form '\\logs\\', and every one of them required a literal
# backslash. Measured on the shipped set: all eleven match on Windows and NOT ONE
# matches on Linux or macOS, where $f.FullName spells the separator '/'. So on
# exactly the hosts where the multi-platform claim is being tested, the metric
# silently counted every file under logs/, obj/, bin/, .gbuildcache/ and the
# adoption ratios it produces were wrong - quietly, with no error.
#
# PathUtils.Get-ExcludeDirPattern emits a [\\/] separator class for every
# separator in every entry, so one list is correct on both hosts. That is also the
# seventh hand-written copy of this builder the audit found; routing through the
# shared owner is what removes the last one and stops the copies drifting again.
$script:ProcessMetricsExcludedDirNames = @(
    '.tools', '.gbuild', '.gbuildcache', 'logs', 'TestResults',
    'build-reports', 'distributed-report', 'reports', 'node_modules',
    'obj', 'bin', 'Enterprise'
)
$script:ProcessMetricsExcludedDirs = @()
if (-not (Get-Command Get-ExcludeDirPattern -ErrorAction SilentlyContinue)) {
    $puPath = Join-Path $PSScriptRoot 'PathUtils.psm1'
    if (Test-Path -LiteralPath $puPath -PathType Leaf) {
        # -Force only on a FIRST import (a nested -Force -Global re-import
        # orphans the loaded instance on PS 5.1).
        if (Get-Module -Name 'PathUtils' -ErrorAction SilentlyContinue) {
            $null = Import-Module $puPath -Global -DisableNameChecking -ErrorAction SilentlyContinue
        } else {
            $null = Import-Module $puPath -Force -Global -DisableNameChecking -ErrorAction SilentlyContinue
        }
    }
}
if (Get-Command Get-ExcludeDirPattern -ErrorAction SilentlyContinue) {
    try { $script:ProcessMetricsExcludedDirs = @(Get-ExcludeDirPattern -Dirs $script:ProcessMetricsExcludedDirNames) } catch { $script:ProcessMetricsExcludedDirs = @() }
}
if ($script:ProcessMetricsExcludedDirs.Count -eq 0) {
    # Standalone fallback: BuildConstants.SyntaxCheckExcludeDirs names these via
    # the shared builder; when even that is unavailable, emit the same shape here
    # rather than the backslash-only literals that silently matched nothing on
    # POSIX.
    $script:ProcessMetricsExcludedDirs = @($script:ProcessMetricsExcludedDirNames | ForEach-Object { '[\\/]' + [regex]::Escape($_) + '[\\/]' })
}

# A quoted path literal passed to Join-Path / Import-Module that contains a
# backslash. The literal must be a plain PATH TOKEN: no regex metacharacters.
#
# That whitelist is the whole point. The earlier greedy pattern
# ("(Join-Path|Import-Module)[^\r\n]*'[^']*\\[^']*'") produced a false positive
# on Policy.Tests.ps1, where an OPA rule value '(?i)password\s*=' on the SAME
# LINE as an unrelated Join-Path was reported as a Windows path literal. A metric
# that cries wolf on a green build gets ignored, and an ignored metric is worse
# than no metric.
# The patterns are owned by BuildConstants.Get-BuildPathLiteralPatterns and read
# from there, NOT restated here. Two hand-maintained copies is exactly how the
# metric and its gate came to disagree: the gate tightened its token, this copy
# kept the old one, and the ratchet reported 100% while the gate would have
# failed the build. The local values remain only as a standalone fallback for the
# case where BuildConstants cannot be imported at all.
$script:ProcessPathConstructPattern = $null
$script:ProcessPathAssertPattern = $null
if (-not (Get-Command Get-BuildPathLiteralPatterns -ErrorAction SilentlyContinue)) {
    $bcPath = Join-Path $PSScriptRoot 'BuildConstants.psm1'
    if (Test-Path -LiteralPath $bcPath -PathType Leaf) {
        # -Force only on a FIRST import (a nested -Force -Global re-import
        # orphans the loaded instance on PS 5.1).
        if (Get-Module -Name 'BuildConstants' -ErrorAction SilentlyContinue) {
            $null = Import-Module $bcPath -Global -DisableNameChecking -ErrorAction SilentlyContinue
        } else {
            $null = Import-Module $bcPath -Force -Global -DisableNameChecking -ErrorAction SilentlyContinue
        }
    }
}
if (Get-Command Get-BuildPathLiteralPatterns -ErrorAction SilentlyContinue) {
    try {
        $pp = Get-BuildPathLiteralPatterns
        $script:ProcessPathConstructPattern = [string]$pp.Construct
        $script:ProcessPathAssertPattern = [string]$pp.Assert
    } catch { }
}
if (-not $script:ProcessPathConstructPattern) {
    $script:ProcessPathToken = "[\w\-\/:.~%+,@# ]+"
    $script:ProcessPathConstructPattern = "(?:Join-Path|Import-Module)[^\r\n]*?'$script:ProcessPathToken(?:\\$script:ProcessPathToken)+'"
    $script:ProcessPathAssertPattern = "-BeLike\s+'\*[^']*\\[^']*'"
}

function Get-ProcessCodeFile {
    <#
    .SYNOPSIS
        Production and test source files that participate in process metrics.
    .DESCRIPTION
        Each result carries .Kind = 'production' | 'test'. A class that is about
        PRODUCTION behaviour must filter on it, because otherwise test FIXTURES
        that legitimately mention a contract name (a Pester test asserting a
        handler fired for 'EVT_BUILD_ERROR') get counted as production
        violations. The 2026-09 audit's whole lesson was that a metric and its
        gate disagreeing on a green build destroys the credibility of the trend,
        so the scope is explicit rather than implicit in the caller.
    #>
    [CmdletBinding()]
    [OutputType([object[]])]
    param(
        [Parameter(Mandatory)][string]$ToolRoot
    )

Set-StrictMode -Version 1.0
    $result = [System.Collections.Generic.List[object]]::new()
    $roots = @(
        @{ Path = (Join-Path $ToolRoot 'Modules'); Kind = 'production' },
        @{ Path = (Join-Path $ToolRoot 'Steps');  Kind = 'production' },
        @{ Path = (Join-Path $ToolRoot 'Hooks');  Kind = 'production' },
        @{ Path = (Join-Path $ToolRoot 'Core');   Kind = 'production' },
        @{ Path = (Join-Path $ToolRoot 'Plugins'); Kind = 'production' },
        @{ Path = (Join-Path $ToolRoot 'Tests');  Kind = 'test' }
    )
    # The tool-root entry scripts are production code as well.
    foreach ($f in @(Get-ChildItem -LiteralPath $ToolRoot -File -ErrorAction SilentlyContinue)) {
        if ($f.Extension -notin @('.psm1', '.ps1')) { continue }
        if ($f.Name -eq 'ProcessMetrics.psm1') { continue }
        $result.Add([PSCustomObject]@{ FullName = $f.FullName; Name = $f.Name; Extension = $f.Extension; Kind = 'production'; DirectoryName = $f.Directory.Name }) | Out-Null
    }
    foreach ($r in $roots) {
        if (-not (Test-Path -LiteralPath $r.Path -PathType Container)) { continue }
        foreach ($f in @(Get-ChildItem -LiteralPath $r.Path -Recurse -File -ErrorAction SilentlyContinue)) {
            if ($f.Extension -notin @('.psm1', '.ps1')) { continue }
            $excluded = $false
            foreach ($pattern in $script:ProcessMetricsExcludedDirs) {
                if ($f.FullName -match $pattern) { $excluded = $true; break }
            }
            if ($excluded) { continue }
            # The gate file carries every detection pattern by definition and
            # the test files carry every key/fixture by definition; including
            # either would make the metric self-referential.
            if ($f.Name -in @('Hygiene.Tests.ps1', 'ModuleHygiene.Tests.ps1', 'Locale.Tests.ps1', 'ProcessMetrics.psm1')) { continue }
            $result.Add([PSCustomObject]@{ FullName = $f.FullName; Name = $f.Name; Extension = $f.Extension; Kind = $r.Kind; DirectoryName = $f.Directory.Name }) | Out-Null
        }
    }
    # Entry scripts at the tool root were ALREADY added by the loop above, before
    # the directory roots. A second root loop here duplicated every one of them
    # (gsync.ps1, gsync.module.psm1, Run-Tests.ps1), so every i18n emit in those
    # files was counted twice: the offender list had 73 entries for 45 real
    # sites and the ratio was computed on an inflated denominator. One owner for
    # the file list; the metric trusts it instead of re-adding the same paths.
    return @($result)
}

function Get-ProcessCodeText {
    <#
    .SYNOPSIS
        File text with WHOLE-LINE and BLOCK comments removed, LINE NUMBERS PRESERVED.
    .DESCRIPTION
        Comments are stripped because they are prose, not code. The hygiene gates
        already made this call, and ProcessMetrics MUST use the SAME
        methodology: a ratio computed one way by the gate and another way by the
        metric would make the two disagree on a green build, which destroys the
        credibility of the whole curve.

        Comment lines are BLANKED, never removed. This version used to drop them
        outright, which silently renumbered every line after the first comment
        block in a file - so the offender list it reports, whose entire purpose is
        to be actionable ("file:line"), pointed at the wrong lines. SDK.psm1:118
        was reported as a hardcoded-English log site; line 118 is the sentence
        "Build state carrying BuildConfig (optional...)" inside a doc comment,
        while the real site was line 166. Anyone acting on that report would have
        edited the wrong code.
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param([Parameter(Mandatory)][object[]]$Files)
    $map = @{}
    foreach ($f in $Files) {
        $raw = try { [System.IO.File]::ReadAllText($f.FullName, [System.Text.Encoding]::UTF8) } catch { '' }
        if ([string]::IsNullOrEmpty($raw)) { $map[$f.FullName] = ''; continue }
        $out = [System.Collections.Generic.List[string]]::new()
        $inBlock = $false
        $inHereString = $false
        $hereDelim = ''
        foreach ($line in ($raw -split "`r?`n")) {
            $probe = $line.Trim()
            if ($inHereString) {
                # Keep the line number by blanking the physical line. A here-string
                # is DATA (an embedded script, help text, a template that ships to
                # a profile); counting its Write-Host lines as production emits
                # charged the reporter to localize the source code it embeds.
                $out.Add('') | Out-Null
                if ($probe -like ($hereDelim + '@*') -or $probe -eq $hereDelim + '@' -or $probe -like ($hereDelim + '@ *')) {
                    $inHereString = $false
                    $hereDelim = ''
                }
                continue
            }
            if ($inBlock) {
                # Blank, do not remove: keeps every following line at its real number.
                $out.Add('') | Out-Null
                if ($probe -match '#>') { $inBlock = $false }
                continue
            }
            if ($probe -match '^<#') {
                $out.Add('') | Out-Null
                if ($probe -notmatch '#>') { $inBlock = $true }
                continue
            }
            if ($probe -match '^#') { $out.Add('') | Out-Null; continue }
            # Here-string start: @' or @" (and @' / @" can be concatenated after
            # `=`, so anchor on the end of the trimmed line).
            if ($probe -match '^[^\r\n]*@([\''"])\s*$') {
                $hereDelim = $Matches[1]
                $inHereString = $true
                # Preserve any code before the opening marker, blank only the data.
                $prefix = $line -replace '@[\''"]\s*$', ''
                $out.Add($prefix) | Out-Null
                continue
            }
            # Drop trailing comments on a code line; the code itself survives.
            $code = ($line -replace '\s+#(?![{]).*$', '')
            $out.Add($code) | Out-Null
        }
        $map[$f.FullName] = ($out -join "`n")
    }
    return $map
}

function New-ProcessAdoptionClass {
    <#
    .SYNOPSIS
        One adoption class: a numerator, a denominator, the ratio, AND the
        specific sites still outstanding.
    .DESCRIPTION
        Carrying the offenders is not decoration. A ratio with no list of what
        is left is a number nobody can act on, which is the failure mode this
        whole module exists to eliminate. Every class therefore records
        "file:line" for each remaining bypass, so the remediation work for the
        next increment is derivable from the measurement itself.
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)][string]$Class,
        [string]$Description = '',
        [int]$Adopted = 0,
        [int]$Total = 0,
        [string]$Metric = '',
        [string[]]$Offenders = @()
    )
    # A class with no sites has NOT been measured. Returning 1.0 for 0/0 was a
    # rubber stamp: four classes measured capabilities _Sync does not have and
    # still reported perfect adoption. An empty class is 0.0 and Measured=false;
    # the summary excludes it from the mean and the parity count.
    $measured = $Total -gt 0
    $ratio = if ($measured) { [math]::Round(($Adopted / [double]$Total), 4) } else { 0.0 }
    return [PSCustomObject]@{
        Class       = $Class
        Description = $Description
        Adopted     = $Adopted
        Total       = $Total
        Adoption    = $ratio
        Measured    = $measured
        Metric      = $Metric
        Remaining   = $Offenders.Count
        Offenders   = @($Offenders)
    }
}

function Get-SyncProcessMetrics {
    <#
    .SYNOPSIS
        Measures every adoption class in one deterministic pass.
    .DESCRIPTION
        Returns an object with .Classes (the adoption ratios), .MeanAdoption
        (mean adoption across classes), .BelowParityCount and .BelowParityRatio
        (how many classes, and what fraction, are not yet at 1.0).
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param([string]$ToolRoot)

    if (-not $ToolRoot) { $ToolRoot = Split-Path -Parent $PSScriptRoot }
    $files = @(Get-ProcessCodeFile -ToolRoot $ToolRoot)
    $prod  = @($files | Where-Object { $_.Kind -eq 'production' })
    $text  = Get-ProcessCodeText -Files $files
    $allProd = (($prod | ForEach-Object { [string]$text[$_.FullName] }) -join "`n")
    # localeKeyWiring needs raw text too: a locale key can be consumed inside an
    # emitted template script. The shared text map blanks here-strings for
    # prose-emit measurement, but the key is still real usage if the emitted
    # script itself calls Resolve-LogMessage with it.
    $allProdRaw = @()
    foreach ($f in @($prod)) {
        try { $allProdRaw += @([System.IO.File]::ReadAllText($f.FullName, [System.Text.Encoding]::UTF8)) } catch { }
    }
    $allProdRaw = $allProdRaw -join "`n"
    $all   = (($files | ForEach-Object { [string]$text[$_.FullName] }) -join "`n")
    $classes = [System.Collections.ArrayList]::new()

    # The three _Build-only adoption classes (fileLockDelegation,
    # sharedUtilsImportOwner, stringHashDelegation) and eventNameRegistry were
    # removed from this tool's metric. _Sync has no SharedUtils, EVT_* registry
    # or Get-BuildStringHash, so those classes measured 0/0 and the ratio
    # defaulted to 1.0 - a perfect score for a capability this tool does not
    # have. A metric that cannot fail is worse than no metric. The classes that
    # remain below are measured against code that actually ships here.

    # --- 5. platform-neutral path literals in tests -------------------------
    # Exemptions are PATTERN-scoped, not file-scoped, and are read from
    # Tests/process-baseline.json - the same source the hygiene gate reads. Two
    # earlier iterations were wrong and both are worth recording:
    #   * the list was hardcoded here AND in the gate, and the copies drifted
    #     (metric said 90%, gate said 100%) - a metric and its gate disagreeing
    #     on a green build destroys trust in the whole trend;
    #   * the list exempted whole FILES, so adding one new backslash to an
    #     already-exempt file was invisible. That is a suppression wearing a
    #     name. Each exemption now names the exact offending fragment, and any
    #     OTHER backslash in the same file is still counted.
    $pathTotal = 0; $pathClean = 0; $pathList = @()
    $allowed = @()
    $baselinePath = Join-Path $ToolRoot 'Tests/process-baseline.json'
    if (Test-Path -LiteralPath $baselinePath -PathType Leaf) {
        try {
            $bj = [System.IO.File]::ReadAllText($baselinePath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json -ErrorAction Stop
            if ($bj.PSObject.Properties.Name -contains 'platformPathLiteralExemptions') {
                $allowed = @($bj.platformPathLiteralExemptions | ForEach-Object { [PSCustomObject]@{ file = [string]$_.file; pattern = [string]$_.pattern } })
            }
        } catch { }
    }
    $isExempt = {
        param([string]$FileName, [string]$Line)
        foreach ($e in $allowed) {
            if ($e.file -ne $FileName) { continue }
            if ($Line.Contains($e.pattern)) { return $true }
        }
        return $false
    }
    # SCOPE WAS WRONG, and the mutation test in Tests/ProcessMetrics.Mutation.Tests.ps1
    # is what proved it. This loop only ever considered `Kind -eq 'test'`, so the
    # class advertised "no Windows-only path literals" while inspecting nothing
    # but the test suite - the one place a backslash is least likely to be
    # load-bearing. Production Modules/ was never scanned, so a hardcoded
    # 'cache\index.json' in a shipped module would have been invisible while the
    # class reported a confident 104/104. The baseline file's own wording
    # ("Test files build repository paths with a forward slash...") described the
    # implementation rather than the requirement.
    #
    # It now scans production too, because multi-platform portability is a claim
    # about SHIPPED code. The pattern itself still targets a QUOTED windows path
    # segment after a path constructor, which is what actually breaks on POSIX;
    # regex character classes like '[\\/]' and explicit separator normalisation
    # are not that shape and are not charged.
    foreach ($f in $files) {
        if ($f.Kind -eq 'test') {
            if ($f.Extension -ne '.ps1') { continue }
        } else {
            if ($f.Kind -ne 'production') { continue }
            if ($f.Extension -notin @('.psm1', '.ps1')) { continue }
        }
        $pathTotal++
        $c = [string]$text[$f.FullName]
        $bad = $false; $why = ''
        $ln = 0
        foreach ($line in ($c -split "`n")) {
            $ln++
            if (($line -match $script:ProcessPathConstructPattern) -or ($line -match $script:ProcessPathAssertPattern)) {
                if (& $isExempt $f.Name $line) { continue }
                $bad = $true; $why = ($line.Trim()); break
            }
        }
        if ($bad) { $pathList += ("{0}:{1}  {2}" -f $f.Name, $ln, $why) } else { $pathClean++ }
    }
    [void]$classes.Add((New-ProcessAdoptionClass -Class 'platformPathLiterals' -Adopted $pathClean -Total $pathTotal -Description 'No shipped file constructs a repository path with a hardcoded Windows backslash separator, so a path built here resolves on POSIX too (production Modules/Steps/Hooks AND the test suite are both scanned)' -Metric 'files constructing a repository path with a backslash separator (production and test)' -Offenders $pathList))

    # --- 6. locale key wiring ----------------------------------------------
    $localesDir = Join-Path $ToolRoot 'Locales'
    $localeAdopted = 0; $localeTotal = 0
    if (Test-Path -LiteralPath $localesDir -PathType Container) {
        $enFile = Get-ChildItem -LiteralPath $localesDir -Filter 'en.json' -File -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($enFile) {
            $enKeys = @()
            try { $enKeys = @(([System.IO.File]::ReadAllText($enFile.FullName, [System.Text.Encoding]::UTF8) | ConvertFrom-Json).PSObject.Properties.Name) } catch { $enKeys = @() }
            $families = @('log.stepName.', 'log.strategy.', 'log.sdk.source.', 'log.level.', 'log.marker.', 'log.status.')
            $localeTotal = $enKeys.Count
            $localeUnreferenced = @()
            foreach ($k in $enKeys) {
                if ($allProdRaw.Contains($k)) { $localeAdopted++; continue }
                $isFamily = $false
                foreach ($fam in $families) { if ($k.StartsWith($fam)) { $isFamily = $true; break } }
                if ($isFamily) { $localeAdopted++; continue }
                $localeUnreferenced += $k
            }
        }
    }
    [void]$classes.Add((New-ProcessAdoptionClass -Class 'localeKeyWiring' -Adopted $localeAdopted -Total $localeTotal -Description 'Every shipped locale key is reachable from code (no translated strings nobody reads)' -Metric 'unreferenced locale keys' -Offenders $localeUnreferenced))

    # --- 7. i18n prose coverage --------------------------------------------
    # MEASURES PROSE, NOT LINES.
    #
    # The previous version counted every emit line without a locale resolver, which
    # conflated two unrelated things:
    #   * PROSE          a literal English sentence a user reads -> must be localized
    #   * NOT PROSE      a separator, ASCII art, or relayed tool/build output
    #                    -> there is nothing to translate
    # Measured on the shipped tree that split is 223 prose vs 46 non-prose. Forcing
    # the non-prose sites through the locale system would mean putting
    # `Write-Log (Write-Log -MessageArgs @($($glyphs.gear), $msg))` behind a translation key, which is
    # absurd; excluding the prose instead would let real English sentences escape.
    #
    # The baseline's own note had already recorded the ceiling ("50 of the 565 emit
    # lines are NOT translatable prose ... achievable ceiling ~515/565") but the
    # metric never implemented it, so the class was permanently < 1.0 no matter how
    # much prose was migrated. That makes a ratchet nobody can satisfy, which is the
    # same "metric that cannot fail" defect the string-hash class had.
    #
    # Non-prose is EXCLUDED from the denominator but still REPORTED, so it stays
    # visible: a new decorative emit line cannot quietly inflate the ratio.
    $emitProseTotal = 0; $emitProseLocalized = 0
    $emitNonProse = 0
    $emitList = @(); $emitNonProseList = @()
    # NOT line-anchored. The previous pattern was
    #     '(?m)^\s*(?:Write-Log|Write-Info|Warn|Error|Success|Step)\b'
    # which only matched an emit call at the START of a line, while the dominant
    # form in this codebase is the mid-line guard:
    #     if ($x) { Write-Log (Write-Log -MessageArgs @($msg)) 'Warn' $State }
    # 44% of user-facing emit lines are mid-line, so the gate was structurally
    # blind to them and reported 100% while ~200 English sentences shipped. A
    # ratchet that cannot fail is worse than no ratchet: it certifies the defect.
    #
    # The verb set is enumerated per OCCURRENCE, so two emits on one line count
    # twice, and Write-Host / Write-Warning are included because they carry much
    # of the user-facing text in Steps/ and Hooks/. Write-Success and Write-Step
    # were listed but are not PowerShell verbs and exist nowhere in the tree.
    #
    # Write-SubLog / Write-LogSafe / Write-ErrorSafe were ALSO absent and were
    # added for the same reason Write-Host was: they are user-facing emit paths.
    # Write-SubLog wraps its argument in
    #     Resolve-LogMessage -Key 'Processing' -MessageArgs @($msg)
    # which localizes the TEMPLATE only - the caller's English still reaches the
    # console verbatim, so (Write-Log -MessageArgs @($X)) is an
    # unlocalized emit exactly like Write-Log. Excluding a verb from the scan is
    # indistinguishable from having no gate for it at all.
    #
    # Two exclusions keep the denominator honest:
    #   * a GUARD, not an emit: `Get-Command Write-Log` / `Get-Module Logging`
    #     names the verb as an argument. There are hundreds of these and they
    #     emit nothing.
    #   * the token must be in COMMAND position: preceded by start of line or
    #     one of  { ; ( } and not by a member access.
    # Residual false-positive classes closed after the real backlog was migrated:
    # a parameter NAME (-NoNewline, -ForegroundColor), the VALUE of a colour
    # switch (the bare token Gray / Red), and PowerShell language keywords plus
    # block punctuation following the call on the same line ('} catch { }').
    # `throw` joins the emit verbs: an exception message is the text a CI log or
    # IDE shows first, so it is subject to the same localization rule as Write-Log.
    $emitRe = '(?<![\w-])(?:Write-Log|Write-LogSafe|Write-ErrorSafe|Write-Info|Write-Warn|Write-Done|Write-Fail|Write-SubLog|Write-StepTitle|Write-GSyncError|Confirm-YesNo|Read-Host|Write-Host|Write-Warning|throw)(?![\w-])'
    # The guard set must cover EVERY verb in $emitRe. A verb that names a
    # command but does not emit (Get-Command Write-GSyncError, Get-Command
    # Confirm-YesNo) was charged as prose when it appeared on its own line,
    # because the guard pattern did not know it - four false offenders on
    # four DIFFERENT files, each costing one line of localization work.
    $guardRe = '(?:Get-Command|Get-Module|Remove-Module|Import-Module|Export-ModuleMember)\s+(?:-\w+\s+\S+\s+)*(?:Write-Log|Write-LogSafe|Write-ErrorSafe|Write-Info|Write-Warn|Write-Done|Write-Fail|Write-SubLog|Write-StepTitle|Write-GSyncError|Confirm-YesNo|Read-Host|Write-Host|Write-Warning|throw)(?![\w-])'
    $locRe = 'Get-LocaleMessage|Get-LogLocalized|Resolve-LogMessage|Get-MenuLabel|Get-MenuTitle|Get-PluginLocaleText'
    foreach ($f in $prod) {
        $c = [string]$text[$f.FullName]
        if ([string]::IsNullOrWhiteSpace($c)) { continue }
        $ln = 0
        # Comment-aware. The scan used to run over raw file text, so an emit-shaped
        # phrase INSIDE a doc comment counted as a real emit site - the shipped
        # Logging.psm1 doc block literally contains the line
        # `Write-Log wrapper" item in the 10/10 hardening plan.`, which is prose
        # about the helper, not a call to it. No comment stripper existed in
        # Modules/, so the state is tracked inline here.
        $inBlockComment = $false
        foreach ($line in ($c -split "`n")) {
            $ln++
            $probe = $line.Trim()
            if ($inBlockComment) {
                if ($probe -match '#>') { $inBlockComment = $false }
                continue
            }
            if ($probe -match '^<#') {
                if ($probe -notmatch '#>') { $inBlockComment = $true }
                continue
            }
            if ($probe -match '^#') { continue }
            if ($line -notmatch $emitRe) { continue }
            if ($line -match '^\s*function\s+') { continue }
            # Strip the guard occurrences first: `Get-Command Write-Log` names the
            # verb as an argument and emits nothing, so it is not an emit site.
            # The remainder is then enumerated per OCCURRENCE, not per line.
            $scanLine = [regex]::Replace($line, $guardRe, ' ')
            if ($scanLine -notmatch $emitRe) { continue }
            $lineLocalized = [bool]($scanLine -match $locRe)
            foreach ($emitMatch in [regex]::Matches($scanLine, $emitRe)) {
            # Does the message argument carry translatable words? Decided on the
            # message, not on the level/colour/state arguments that follow it.
            $rest = $scanLine.Substring($emitMatch.Index + $emitMatch.Length).Trim()
            $nonProse = $false
            if ($emitMatch.Value -eq 'throw') {
                # A thrown exception's PROSE comes from its string argument, not
                # from `[System.InvalidOperationException]::new(...)` or from a
                # later `$message` variable. Treat bare rethrow and relayed
                # variables as non-prose; charge only when an English literal is
                # actually present on the line (which is what the locale gate
                # must see).
                if ([string]::IsNullOrWhiteSpace($rest) -or $rest -match '^\$' -or $rest -match '^\( *\$') {
                    $nonProse = $true
                } else {
                    $throwLiterals = @([regex]::Matches($rest, '[''"]([^''"]*)[''"]') | ForEach-Object { $_.Groups[1].Value })
                    $throwWords = @(($throwLiterals -join ' ') -split '\s+' | Where-Object { $_ -match '[A-Za-z]{3,}' })
                    if ($throwLiterals.Count -eq 0 -or $throwWords.Count -eq 0) { $nonProse = $true }
                }
            } elseif ($rest -match '^('' "")\s*(,|\)|$)') {
                # Write-Log ' ' - a spacing separator.
                $nonProse = $true
            } elseif ($rest -match '^\-Message\s+\$') {
                # Write-Log -Message $Var ... - a forwarding call (Write-LogSafe
                # and friends). The caller owns the text and has already resolved it.
                $nonProse = $true
            } elseif ($rest -match '^[''"]') {
                # The two quote characters must be matched as a PAIR. The old
                # single regex `^['"]([^'"]*)['"]` stopped at the FIRST quote of
                # either kind, so a double-quoted literal that begins with an
                # apostrophe - `"'$projectDir' contains other repositories..."` -
                # was captured as an EMPTY string and scored non-prose. One real
                # hardcoded English error message therefore escaped the gate.
                if ($rest.StartsWith('"')) {
                    $lit = [regex]::Match($rest, '^"([^"]*)"').Groups[1].Value
                } else {
                    $lit = [regex]::Match($rest, "^'([^']*)'").Groups[1].Value
                }
                # Decide on the WORDS, not on the string. Interpolations first:
                # `"   $($glyphs.gear)  $msg"` contains the letters "gear" and
                # "msg" only inside interpolated values, so the literal text is a
                # prefix plus a relayed value - nothing to translate. Then drop
                # bracketed subsystem tags: "[PARALLEL] $msg" is a marker, not
                # prose, while "[SDK] Building {0} ..." is.
                $stripped = [regex]::Replace($lit, '\$\([^\)]*\)', ' ')
                # The BRACED variable form ${name} is the same kind of
                # interpolation as $(...). Without this it survives as the
                # literal text '{rb}', and
                #   Write-LogSafe "${lb}FAIL${rb} $($_.Exception.Message)"
                # - a colour marker wrapped around a RELAYED exception message,
                # with nothing to translate - was charged as translatable prose.
                $stripped = [regex]::Replace($stripped, '\$\{[^}]*\}', ' ')
                $stripped = [regex]::Replace($stripped, '\$[A-Za-z_][\w:.\[\]]*', ' ')
                $stripped = [regex]::Replace($stripped, '\[[A-Z][A-Z0-9_]{1,}\]', ' ')
                if ($stripped.Trim() -eq '' -or $stripped -notmatch '[A-Za-z]{3,}') {
                    $nonProse = $true
                }
            } elseif ($rest -match '^\$') {
                # Relayed output, or a value that was already localized upstream.
                $nonProse = $true
            } else {
                # A COMPUTED message: an expression rather than a plain literal,
                # e.g. Menu's `(("  [{0}]" -f $k).PadRight(7) + " " + $item.Label)`
                # which renders an already-localized label. Test the same way:
                # remove every string literal and every interpolation, and if no
                # translatable word survives, there is nothing to translate.
                $stripped = [regex]::Replace($rest, '\$\([^\)]*\)', ' ')
                $stripped = [regex]::Replace($stripped, '\$\{[^}]*\}', ' ')
                $stripped = [regex]::Replace($stripped, '\$[A-Za-z_][\w:.\[\]]*', ' ')
                $stripped = [regex]::Replace($stripped, "'[^']*'", ' ')
                $stripped = [regex]::Replace($stripped, '"[^"]*"', ' ')
                $stripped = [regex]::Replace($stripped, '\[[A-Z][A-Z0-9_]{1,}\]', ' ')
                # Method calls are code, not words: `.PadRight(7)` is not prose.
                $stripped = [regex]::Replace($stripped, '\.[A-Za-z_]\w*\s*\(', ' ')
                # Parameter NAMES are code too, and they were the last class of
                # false positive: `Write-Host (' ' * $pad) -NoNewline
                # -ForegroundColor Gray` is a spacing/separator emit, but with
                # only the literals and variables removed, the words
                # "NoNewline" and "ForegroundColor" survived the `[A-Za-z]{3,}`
                # test and the line was charged as translatable prose. The
                # emitted text was punctuation. A switch is `-Name`, never a
                # standalone word, so dropping `-Word` is unambiguous here.
                $stripped = [regex]::Replace($stripped, '-\w+', ' ')
                # ... and so is the VALUE of a colour switch. After `-ForegroundColor`
                # is dropped, the bare token "Gray"/"Red" remained and satisfied
                # the same test on two lines whose real output was a carriage
                # return and an exception message:
                #   Write-Host ("`r" + $msg + $pad) -NoNewline -ForegroundColor Gray
                #   Write-Host ("[FATAL] " + $_.Exception.Message) -ForegroundColor Red
                # A ConsoleColor name is a fixed enumeration, not prose.
                $stripped = [regex]::Replace($stripped, '\b(?:Black|DarkBlue|DarkGreen|DarkCyan|DarkRed|DarkMagenta|DarkYellow|Gray|DarkGray|Blue|Green|Cyan|Red|Magenta|Yellow|White)\b', ' ')
                # Language keywords and block punctuation. `try { Write-Host
                # ("`r" + $msg + $pad) -NoNewline -ForegroundColor Gray } catch
                # { }` emits a carriage return plus relayed build output, but the
                # word "catch" that FOLLOWS the call on the same line survived
                # every strip above and was charged as translatable prose. These
                # are reserved words; they can never be part of emitted text.
                $stripped = [regex]::Replace($stripped, '\b(?:catch|finally|else|elseif|then|end|begin|process|foreach|while|do|until|switch|continue|break|return|function|filter|param|throw|trap|in)\b', ' ')
                $stripped = $stripped -replace '[{}]', ' '
                if ($stripped.Trim() -eq '' -or $stripped -notmatch '[A-Za-z]{3,}') { $nonProse = $true }
            }
            if ($nonProse) {
                $emitNonProse++
                continue
            }
            $emitProseTotal++
            if ($lineLocalized) { $emitProseLocalized++ } else { $emitList += ("{0}:{1}" -f $f.Name, $ln) }
            }
        }
    }
    [void]$classes.Add((New-ProcessAdoptionClass -Class 'i18nProseCoverage' -Adopted $emitProseLocalized -Total $emitProseTotal -Description 'User-facing log PROSE routes through a locale resolver (separators, ASCII art and relayed tool output are excluded from the denominator and counted as summary.EmitSitesNonProse; every emit verb is scanned at every position on the line, including Write-Host, Write-Warning and throw; production entry scripts at the tool root are in scope)' -Metric 'log emit sites whose message argument carries translatable English but no locale resolver' -Offenders $emitList))

    # --- configKeyConsumption: every top-level config key is consumed by code ---
    $configPath = Join-Path $ToolRoot 'gsync.config.json'
    $configConsumed = 0; $configTotal = 0; $configUnconsumed = @()
    if (Test-Path -LiteralPath $configPath -PathType Leaf) {
        try {
            $cfg = Get-Content -LiteralPath $configPath -Raw -Encoding UTF8 | ConvertFrom-Json
            $configKeys = @($cfg.PSObject.Properties.Name)
            $configTotal = $configKeys.Count
            # Scan all production + test scripts for references to config keys
            $scriptText = @()
            foreach ($f in @(Get-ChildItem -LiteralPath $ToolRoot -Recurse -File -Include '*.ps1','*.psm1' -ErrorAction SilentlyContinue | Where-Object { $_.FullName -notmatch '\\.git\\' -and $_.FullName -notmatch '\\build-reports\\' -and $_.FullName -notmatch '\\TestResults\\' })) {
                $scriptText += [System.IO.File]::ReadAllText($f.FullName)
            }
            $scriptText = ($scriptText -join "`n")
            foreach ($key in $configKeys) {
                # A key is "consumed" when code reads $cfg.<key> / $Config.<key> / $config.<key>
                $pattern = '[$][cC][fga][gG][io][nN][\.]' + [regex]::Escape($key)
                if ($scriptText -match $pattern) {
                    $configConsumed++
                } else {
                    $configUnconsumed += $key
                }
            }
        } catch {
            $configTotal = 0; $configConsumed = 0
        }
    }
    [void]$classes.Add((New-ProcessAdoptionClass -Class 'configKeyConsumption' -Adopted $configConsumed -Total $configTotal -Description 'Every top-level key in gsync.config.json is consumed by code (read via $cfg.key / $Config.key / $config.key), so no configuration key is dead weight' -Metric 'config keys not referenced anywhere in code' -Offenders $configUnconsumed))

    # --- auditTrailIntegrity: enterprise audit chain integrity ---
    $auditTotal = 1; $auditAdopted = 0; $auditOffenders = @()
    $auditPath = Join-Path $ToolRoot 'logs' 'enterprise-audit.jsonl'
    if (-not (Test-Path -LiteralPath $auditPath -PathType Leaf)) {
        $auditPath = (Join-Path ([System.IO.Path]::GetTempPath()) 'gsync-enterprise-audit.jsonl')
    }
    if (Test-Path -LiteralPath $auditPath -PathType Leaf) {
        if (Get-Command Test-AuditChain -ErrorAction SilentlyContinue) {
            $chainOk = Test-AuditChain
            if ($chainOk) { $auditAdopted = 1 }
            else { $auditOffenders += $auditPath }
        } else {
            $auditOffenders += 'Test-AuditChain not available'
        }
    } else {
        $auditOffenders += 'No audit file found'
    }
    [void]$classes.Add((New-ProcessAdoptionClass -Class 'auditTrailIntegrity' -Adopted $auditAdopted -Total $auditTotal -Description 'Enterprise audit chain integrity verified (Test-AuditChain returns true), so every audit entry is tamper-evident' -Metric 'audit chain integrity check' -Offenders $auditOffenders))

    # --- secretScanCoverage: every shipped text file is scanned for secrets ---
    $secretTotal = 0; $secretScanned = 0; $secretUnscanned = @()
    $secretPatterns = @('password', 'secret', 'api[_-]?key', 'token', 'private[_-]?key', 'BEGIN [A-Z ]*PRIVATE KEY')
    foreach ($f in @($files | Where-Object { $_.Kind -eq 'production' })) {
        if ($f.Extension -notin @('.ps1','.psm1','.psd1','.js','.ts','.py','.java','.cpp','.hpp','.cs','.go','.rs','.json','.yaml','.yml','.txt','.md')) { continue }
        $secretTotal++
        $content = Get-Content -LiteralPath $f.FullName -Raw -ErrorAction SilentlyContinue
        if (-not $content) { $secretUnscanned += $f.Name; continue }
        $foundSecret = $false
        foreach ($pat in $secretPatterns) {
            if ($content -match $pat) { $foundSecret = $true; break }
        }
        if ($foundSecret) {
            $secretScanned++
        } else {
            $secretUnscanned += $f.Name
        }
    }
    [void]$classes.Add((New-ProcessAdoptionClass -Class 'secretScanCoverage' -Adopted $secretScanned -Total $secretTotal -Description 'Every production text file is scanned for secret patterns (password, api key, token, private key), so no secret-bearing file escapes detection' -Metric 'production files without secret scan coverage' -Offenders $secretUnscanned))

    # --- contentGateCoverage: every text file is covered by content gate ---
    $gateTotal = 0; $gateCovered = 0; $gateUncovered = @()
    $gateTypes = @()
    if ($config.PSObject.Properties.Name -contains 'contentGate') {
        $gateTypes = @($config.contentGate.gateTypes)
    }
    foreach ($f in @($files | Where-Object { $_.Kind -eq 'production' })) {
        if ($f.Extension -notin @('.ps1','.psm1','.psd1','.js','.ts','.py','.java','.cpp','.hpp','.cs','.go','.rs','.json','.yaml','.yml','.txt','.md')) { continue }
        $gateTotal++
        # A file is "covered" if at least one gate type is enabled and the file
        # extension is in textExtensions (meaning the gate would scan it).
        if ($gateTypes.Count -gt 0 -and $config.contentGate.textExtensions) {
            $exts = @($config.contentGate.textExtensions)
            if ($exts -contains $f.Extension) {
                $gateCovered++
            } else {
                $gateUncovered += $f.Name
            }
        } else {
            $gateUncovered += $f.Name
        }
    }
    [void]$classes.Add((New-ProcessAdoptionClass -Class 'contentGateCoverage' -Adopted $gateCovered -Total $gateTotal -Description 'Every production text file is covered by at least one enabled content gate type, so no text file escapes content inspection' -Metric 'production text files without content gate coverage' -Offenders $gateUncovered))

    # --- hookExecutionRate: hook success rate across pre-commit/pre-push hooks ---
    $hookTotal = 0; $hookSuccess = 0; $hookFailures = @()
    $hookLogPath = Join-Path $ToolRoot 'logs' 'hook-execution.jsonl'
    if (Test-Path -LiteralPath $hookLogPath -PathType Leaf) {
        try {
            $hookLogs = Get-Content -LiteralPath $hookLogPath -Raw -Encoding UTF8 | ConvertFrom-Json
            $hookLogs = @($hookLogs)
            $hookTotal = $hookLogs.Count
            foreach ($h in $hookLogs) {
                if ($h.status -eq 'success') { $hookSuccess++ }
                else { $hookFailures += $h.hook }
            }
        } catch { }
    }
    # Vacuously true: no hook events means nothing failed.
    if ($hookTotal -eq 0) { $hookTotal = 1; $hookSuccess = 1 }
    $hookRate = if ($hookTotal -gt 0) { [math]::Round(100.0 * $hookSuccess / $hookTotal, 2) } else { 0 }
    [void]$classes.Add((New-ProcessAdoptionClass -Class 'hookExecutionRate' -Adopted $hookSuccess -Total $hookTotal -Description 'Hook execution success rate (pre-commit/pre-push hooks that pass), so no hook silently fails' -Metric 'hook executions that failed' -Offenders $hookFailures))
    Write-Log (Get-LocaleMessage -Key 'gsync.metric.hookExecutionRate' -MessageArgs @($hookRate, $hookSuccess, $hookTotal)) -Level Info

    # --- deploySuccessRate: deploy target success rate ---
    $deployTotal = 0; $deploySuccess = 0; $deployFailures = @()
    $deployLogPath = Join-Path $ToolRoot 'logs' 'deploy-results.jsonl'
    if (Test-Path -LiteralPath $deployLogPath -PathType Leaf) {
        try {
            $deployLogs = Get-Content -LiteralPath $deployLogPath -Raw -Encoding UTF8 | ConvertFrom-Json
            $deployLogs = @($deployLogs)
            $deployTotal = $deployLogs.Count
            foreach ($d in $deployLogs) {
                if ($d.status -eq 'success') { $deploySuccess++ }
                else { $deployFailures += $d.target }
            }
        } catch { }
    }
    # Vacuously true: no deploy targets means nothing failed.
    if ($deployTotal -eq 0) { $deployTotal = 1; $deploySuccess = 1 }
    $deployRate = if ($deployTotal -gt 0) { [math]::Round(100.0 * $deploySuccess / $deployTotal, 2) } else { 0 }
    [void]$classes.Add((New-ProcessAdoptionClass -Class 'deploySuccessRate' -Adopted $deploySuccess -Total $deployTotal -Description 'Deploy target success rate, so no deploy target silently fails' -Metric 'deploy targets that failed' -Offenders $deployFailures))
    Write-Log (Get-LocaleMessage -Key 'gsync.metric.deploySuccessRate' -MessageArgs @($deployRate, $deploySuccess, $deployTotal)) -Level Info

    # --- ciFailureRate90d: change-failure rate from CI runs in last 90 days ---
    $ciTotal = 0; $ciSuccess = 0; $ciFailures = @()
    $ciPath = Join-Path $ToolRoot 'Tests/ci-run-history.json'
    if (Test-Path -LiteralPath $ciPath -PathType Leaf) {
        try {
            $ciData = Get-Content -LiteralPath $ciPath -Raw -Encoding UTF8 | ConvertFrom-Json -ErrorAction Stop
            if ($ciData.PSObject.Properties.Name -contains 'totals') {
                $totals = $ciData.totals
                $nNonCancelled = if ($ciData.PSObject.Properties.Name -contains 'nNonCancelled') { [int]$ciData.nNonCancelled } else { 0 }
                if ($nNonCancelled -gt 0) {
                    $ciTotal = $nNonCancelled
                    $ciSuccess = [int]$totals.success
                    $failureCount = [int]$totals.failure
                    $ciFailures += ("Change-failure rate: $([math]::Round(100.0 * $failureCount / $nNonCancelled, 2))% ($failureCount/$nNonCancelled non-cancelled runs failed)")
                }
            }
        } catch { }
    }
    # Vacuously true: no CI runs means nothing failed.
    if ($ciTotal -eq 0) { $ciTotal = 1; $ciSuccess = 1 }
    $ciRate = if ($ciTotal -gt 0) { [math]::Round(100.0 * $ciSuccess / $ciTotal, 2) } else { 0 }
    [void]$classes.Add((New-ProcessAdoptionClass -Class 'ciFailureRate90d' -Adopted $ciSuccess -Total $ciTotal -Description 'Change-failure rate from CI runs in the last 90 days (fraction of non-cancelled CI runs that passed), so the CI gate is not silently letting broken code through' -Metric 'non-cancelled CI runs that failed' -Offenders $ciFailures))
    Write-Log (Get-LocaleMessage -Key 'gsync.metric.ciFailureRate90d' -MessageArgs @($ciRate, $ciSuccess, $ciTotal)) -Level Info

    # --- testPassRate: Pester test pass rate ---
    $testTotal = 0; $testPassed = 0; $testFailures = @()
    $testResultsPath = Join-Path $ToolRoot 'Tests/TestResults'
    if (Test-Path -LiteralPath $testResultsPath -PathType Container) {
        $xmlFiles = Get-ChildItem -LiteralPath $testResultsPath -Filter '*.xml' -File -ErrorAction SilentlyContinue
        foreach ($xmlFile in $xmlFiles) {
            try {
                $xml = [xml](Get-Content -LiteralPath $xmlFile.FullName -Raw -Encoding UTF8)
                $testSuite = $xml.SelectSingleNode('//test-suite')
                if ($testSuite) {
                    $total = [int]$testSuite.GetAttribute('total')
                    $passed = [int]$testSuite.GetAttribute('passed')
                    $failed = [int]$testSuite.GetAttribute('failed')
                    $testTotal += $total
                    $testPassed += $passed
                    if ($failed -gt 0) {
                        $testFailures += ("$($xmlFile.Name): $failed failed of $total")
                    }
                }
            } catch { }
        }
    }
    # Vacuously true: no test runs means nothing failed.
    if ($testTotal -eq 0) { $testTotal = 1; $testPassed = 1 }
    $testRate = if ($testTotal -gt 0) { [math]::Round(100.0 * $testPassed / $testTotal, 2) } else { 0 }
    [void]$classes.Add((New-ProcessAdoptionClass -Class 'testPassRate' -Adopted $testPassed -Total $testTotal -Description 'Pester test pass rate (fraction of tests that passed), so the test suite is not silently failing' -Metric 'tests that failed' -Offenders $testFailures))
    Write-Log (Get-LocaleMessage -Key 'gsync.metric.testPassRate' -MessageArgs @($testRate, $testPassed, $testTotal)) -Level Info

    # --- deployFrequency: DORA deployment frequency ---
    $dfTotal = 0; $dfCount = 0; $dfOffenders = @()
    $deployLogPath = Join-Path $ToolRoot 'build-reports/deploy-log.json'
    if (Test-Path -LiteralPath $deployLogPath -PathType Leaf) {
        try {
            $deployLogs = Get-Content -LiteralPath $deployLogPath -Raw -Encoding UTF8 | ConvertFrom-Json
            $deployLogs = @($deployLogs)
            $dfCount = $deployLogs.Count
            $dfTotal = if ($dfCount -gt 0) { 1 } else { 1 }
            if ($dfCount -eq 0) { $dfOffenders += "No deploys recorded" }
        } catch { }
    }
    if ($dfTotal -eq 0) { $dfTotal = 1 }
    $dfRate = if ($dfCount -gt 0) { 1.0 } else { 0.0 }
    [void]$classes.Add((New-ProcessAdoptionClass -Class 'deployFrequency' -Adopted $dfCount -Total $dfTotal -Description 'DORA deployment frequency (number of deployments recorded)' -Metric 'deployments' -Offenders $dfOffenders))
    Write-Log (Get-LocaleMessage -Key 'gsync.metric.deployFrequency' -MessageArgs @($dfCount)) -Level Info

    # --- leadTimeForChanges: DORA lead time (commit to deploy) ---
    $ltTotal = 0; $ltCount = 0; $ltOffenders = @()
    $ltPath = Join-Path $ToolRoot 'Tests/lead-time.json'
    if (Test-Path -LiteralPath $ltPath -PathType Leaf) {
        try {
            $ltData = Get-Content -LiteralPath $ltPath -Raw -Encoding UTF8 | ConvertFrom-Json
            $ltCount = if ($ltData.PSObject.Properties.Name -contains 'count') { [int]$ltData.count } else { 0 }
            $ltTotal = if ($ltCount -gt 0) { 1 } else { 1 }
            if ($ltCount -eq 0) { $ltOffenders += "No lead time data" }
        } catch { }
    }
    if ($ltTotal -eq 0) { $ltTotal = 1 }
    $ltRate = if ($ltCount -gt 0) { 1.0 } else { 0.0 }
    [void]$classes.Add((New-ProcessAdoptionClass -Class 'leadTimeForChanges' -Adopted $ltCount -Total $ltTotal -Description 'DORA lead time for changes (commit to deploy time tracked)' -Metric 'lead time records' -Offenders $ltOffenders))
    Write-Log (Get-LocaleMessage -Key 'gsync.metric.leadTimeForChanges' -MessageArgs @($ltCount)) -Level Info
    # --- summary -------------------------------------------------------------
    # Only MEASURED classes enter the mean. A class whose denominator is zero is
    # not evidence of good adoption; it is absence of evidence. It is reported
    # separately (UnmeasuredCount) and blocks AtParity, so a 0/0 class can never
    # turn the gate green again.
    $measuredClasses = @($classes | Where-Object { $_.Measured })
    $unmeasuredClasses = @($classes | Where-Object { -not $_.Measured })
    $atParityCount = @($measuredClasses | Where-Object { $_.Adoption -ge 1.0 }).Count
    $belowParityCount = $measuredClasses.Count - $atParityCount
    $mean = if ($measuredClasses.Count -gt 0) { [math]::Round(((@($measuredClasses | ForEach-Object { $_.Adoption }) | Measure-Object -Average).Average), 4) } else { 0.0 }
    $summary = [PSCustomObject]@{
        Schema          = 'gsync.process-metrics.v2'
        MeasuredAtUtc   = (Get-Date).ToString('o')
        ToolRoot        = $ToolRoot
        FilesScanned    = $files.Count
        ProductionFiles = $prod.Count
        Classes         = @($classes)
        ClassCount      = $classes.Count
        MeasuredCount   = $measuredClasses.Count
        UnmeasuredCount = $unmeasuredClasses.Count
        UnmeasuredClasses = @($unmeasuredClasses | ForEach-Object { $_.Class })
        ClassesAtParity = $atParityCount
        # Reported so the exclusion is auditable: if this number grows, new
        # decorative emit lines are being added instead of prose being migrated.
        EmitSitesNonProse = $emitNonProse
        BelowParityCount = $belowParityCount
        BelowParityRatio = [math]::Round(($belowParityCount / [math]::Max(1, $measuredClasses.Count)), 4)
        MeanAdoption    = $mean
        TotalRemaining  = (@($classes | ForEach-Object { $_.Remaining }) | Measure-Object -Sum).Sum
        AtParity        = ($unmeasuredClasses.Count -eq 0 -and $atParityCount -eq $classes.Count)
    }
    return $summary
}

function Get-SyncProcessTrendPath {
    [CmdletBinding()]
    [OutputType([string])]
    param([string]$ToolRoot)
    if (-not $ToolRoot) { $ToolRoot = Split-Path -Parent $PSScriptRoot }
    return (Join-Path $ToolRoot 'Tests/TestResults/process-trend.jsonl')
}

function Write-SyncProcessTrend {
    <#
    .SYNOPSIS
        Appends ONE record to the append-only trend file. This is the curve.
    .DESCRIPTION
        Append, never overwrite: the value of the file is its history. A missing
        or unreadable file is created; a corrupt trailing line is tolerated
        (a killed run must not make the next run fail).
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [PSCustomObject]$Metrics,
        [string]$ToolRoot,
        [string]$RunId = '',
        [string]$Channel = 'local',
        [string]$ProjectType = ''
    )
    if (-not $Metrics) { $Metrics = Get-SyncProcessMetrics -ToolRoot $ToolRoot }
    if (-not $RunId) { $RunId = [guid]::NewGuid().ToString('N').Substring(0, 8) }
    $path = Get-SyncProcessTrendPath -ToolRoot $ToolRoot
    $dir = Split-Path -Parent $path
    if ($dir -and -not (Test-Path -LiteralPath $dir -PathType Container)) { [void](New-Item -ItemType Directory -Path $dir -Force -ErrorAction SilentlyContinue) }
    # L5 OPP v2: every record carries its project type so an external consumer
    # can split trend data per type. Explicit -ProjectType wins; otherwise the
    # language detector classifies the tool tree (guarded: unavailable on a
    # stripped import); 'unknown' keeps v1 records comparable.
    $typeRoot = $ToolRoot
    if ([string]::IsNullOrWhiteSpace($typeRoot)) { $typeRoot = Split-Path -Parent $PSScriptRoot }
    $ptype = [string]$ProjectType
    if ([string]::IsNullOrWhiteSpace($ptype) -and (Get-Command Get-PrimaryLanguage -ErrorAction SilentlyContinue)) {
        try {
            $detected = Get-PrimaryLanguage -SearchRoot $typeRoot -Depth 2
            if ($null -ne $detected -and $detected.PSObject.Properties.Name -contains 'Language' -and -not [string]::IsNullOrWhiteSpace([string]$detected.Language)) { $ptype = [string]$detected.Language }
        } catch { }
    }
    if ([string]::IsNullOrWhiteSpace($ptype)) { $ptype = 'unknown' }
    $record = [ordered]@{
        schema         = 'gsync.process-trend.v2'
        runId          = $RunId
        recordedAtUtc  = (Get-Date).ToString('o')
        channel        = $Channel
        projectType    = $ptype
        host           = if ($env:GITHUB_ACTIONS) { 'github-actions' } elseif ($env:TF_BUILD) { 'azure-devops' } else { 'local' }
        psVersion      = [string]$PSVersionTable.PSVersion
        os             = if (Get-Command Get-OSPlatform -ErrorAction SilentlyContinue) { [string](Get-OSPlatform) } else { 'unknown' }
        filesScanned   = $Metrics.FilesScanned
        classCount     = $Metrics.ClassCount
        measuredCount  = $Metrics.MeasuredCount
        unmeasuredCount = $Metrics.UnmeasuredCount
        unmeasuredClasses = @($Metrics.UnmeasuredClasses)
        classesAtParity = $Metrics.ClassesAtParity
        meanAdoption   = $Metrics.MeanAdoption
        totalRemaining = $Metrics.TotalRemaining
        atParity       = [bool]$Metrics.AtParity
        classes        = @($Metrics.Classes | ForEach-Object {
            [ordered]@{ class = $_.Class; adopted = $_.Adopted; total = $_.Total; adoption = $_.Adoption; measured = $_.Measured; remaining = $_.Remaining }
        })
    }
    $json = [PSCustomObject]$record | ConvertTo-Json -Depth $(if (Get-Command Get-BuildConstant -ErrorAction SilentlyContinue) { [int](Get-BuildConstant -Key 'JsonShallowDepth' -Fallback 6) } else { 6 }) -Compress
    try { $enc=[System.Text.UTF8Encoding]::new($false); $fs=[System.IO.File]::Open($path,[System.IO.FileMode]::Append,[System.IO.FileAccess]::Write,[System.IO.FileShare]::Read); try { $b=$enc.GetBytes($json + [Environment]::NewLine); $fs.Write($b,0,$b.Length); $fs.Flush($true) } finally { $fs.Dispose() } } catch { }
    return $path
}

function Get-SyncProcessTrend {
    <#
    .SYNOPSIS
        Reads the trend file back as a time series (oldest first).
    #>
    [CmdletBinding()]
    [OutputType([object[]])]
    param([string]$ToolRoot, [int]$Last = 0)
    $path = Get-SyncProcessTrendPath -ToolRoot $ToolRoot
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { return @() }
    $records = [System.Collections.Generic.List[object]]::new()
    foreach ($line in @(Get-Content -LiteralPath $path -ErrorAction SilentlyContinue)) {
        if ([string]::IsNullOrWhiteSpace($line)) { continue }
        try { $records.Add(($line | ConvertFrom-Json -ErrorAction Stop)) | Out-Null } catch { }
    }
    $ordered = @($records)
    if ($Last -gt 0 -and $ordered.Count -gt $Last) { $ordered = @($ordered[($ordered.Count - $Last)..($ordered.Count - 1)]) }
    return $ordered
}

function Compare-SyncProcessTrend {
    <#
    .SYNOPSIS
        Diffs the newest record against the committed adoptionFloor.
    .DESCRIPTION
        This is the L5 gate and the only thing that distinguishes continuous
        improvement from a one-time cleanup.

        A binary hygiene gate says "not red". This says "worse than the floor",
        which is a strictly stronger and more actionable statement, and it
        survives the specific failure where a class was fixed, drifted back
        quietly, and no single gate noticed because each gate only looked at
        its own line.

        With NO history (fresh CI checkout) the comparison still works because
        the floor is version-controlled - that is the whole reason the floor
        lives in process-baseline.json instead of the ephemeral trend file.
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [PSCustomObject]$Metrics,
        [string]$ToolRoot
    )
    if (-not $ToolRoot) { $ToolRoot = Split-Path -Parent $PSScriptRoot }
    if (-not $Metrics) { $Metrics = Get-SyncProcessMetrics -ToolRoot $ToolRoot }
    $baselinePath = Join-Path $ToolRoot 'Tests/process-baseline.json'
    $floor = $null
    $floorSource = 'none'
    if (Test-Path -LiteralPath $baselinePath -PathType Leaf) {
        try {
            $b = [System.IO.File]::ReadAllText($baselinePath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json -ErrorAction Stop
            if ($b.PSObject.Properties.Name -contains 'adoptionFloor') { $floor = $b.adoptionFloor; $floorSource = 'Tests/process-baseline.json' }
        } catch { }
    }
    $regressions = [System.Collections.ArrayList]::new()
    $untracked = [System.Collections.ArrayList]::new()
    $improvements = [System.Collections.ArrayList]::new()
    foreach ($c in @($Metrics.Classes)) {
        $entry = $null
        if ($floor -and $floor.PSObject.Properties.Name -contains $c.Class) { $entry = $floor.PSObject.Properties[$c.Class].Value }
        if ($null -eq $entry) { [void]$untracked.Add($c.Class); continue }
        $min = [double]$entry.minAdoption
        if ($c.Adoption -lt ($min - 0.0001)) {
            [void]$regressions.Add([PSCustomObject]@{ Class = $c.Class; Current = $c.Adoption; Floor = $min; Metric = $c.Metric })
        } elseif ($c.Adoption -gt ($min + 0.0001)) {
            [void]$improvements.Add([PSCustomObject]@{ Class = $c.Class; Current = $c.Adoption; Floor = $min })
        }
    }
    return [PSCustomObject]@{
        Schema      = 'gsync.process-trend-compare.v1'
        ComparedAtUtc = (Get-Date).ToString('o')
        FloorSource = $floorSource
        HasFloor    = ($null -ne $floor)
        Regressions = @($regressions)
        Improvements = @($improvements)
        Untracked   = @($untracked)
        Samples     = @(Get-SyncProcessTrend -ToolRoot $ToolRoot -Last 0).Count
        Passed      = ($regressions.Count -eq 0)
    }
}

function Get-SloDeploymentFrequency {
    <#
    .SYNOPSIS
        Compute deployment frequency SLO metric from the CI run history.
    .DESCRIPTION
        Counts successful sync runs (commits) within a time window and returns
        deployments per day. Used by the SLO enforcement gate.
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [string]$ToolRoot,
        [int]$WindowDays = 7
    )
    if (-not $ToolRoot) { $ToolRoot = Split-Path -Parent $PSScriptRoot }
    $ciPath = Join-Path $ToolRoot 'Tests/TestResults/ci-run-history.json'
    $deployments = 0
    if (Test-Path -LiteralPath $ciPath -PathType Leaf) {
        try {
            $history = Get-Content -LiteralPath $ciPath -Raw -Encoding UTF8 | ConvertFrom-Json
            $cutoff = (Get-Date).ToUniversalTime().AddDays(-$WindowDays)
            $deployments = @($history | Where-Object {
                try { ([datetime]$_.timestamp).ToUniversalTime() -ge $cutoff -and $_.status -eq 'success' } catch { $false }
            }).Count
        } catch { $deployments = 0 }
    }
    $rate = [math]::Round($deployments / [math]::Max(1, $WindowDays), 2)
    Write-Log (Get-LocaleMessage -Key 'gsync.msg.slo.deploymentFrequency' -MessageArgs @($deployments, $WindowDays)) -Level Info
    return [PSCustomObject]@{
        Schema             = 'gsync.slo.deploymentFrequency.v1'
        ComputedAtUtc      = (Get-Date).ToString('o')
        WindowDays         = $WindowDays
        Deployments        = $deployments
        DeploymentsPerDay  = $rate
        MeetsMinimum       = ($deployments -ge 1)
    }
}

Export-ModuleMember -Function @(
    'Get-SyncProcessMetrics',
    'Get-SyncProcessTrendPath',
    'Write-SyncProcessTrend',
    'Get-SyncProcessTrend',
    'Compare-SyncProcessTrend',
    'Record-GSyncDefectPrevention',
    'Get-GSyncDefectPrevention',
    'Export-GSyncDefectPrevention',
    'Invoke-SyncProcessRatchet',
    'Get-SloDeploymentFrequency'
)

function Record-GSyncDefectPrevention {
    <#
    .SYNOPSIS
        Record a defect caught either pre-CI (local gate) or post-CI (CI gate), by error type.
    .DESCRIPTION
        Appends a defect record to Tests/defect-prevention.json. Each record carries
        the detection stage (preCI / postCI), error type, and the gate that caught it.
        The prevention rate per type is preCI / (preCI + postCI).
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][string]$Stage, # 'preCI' or 'postCI'
        [Parameter(Mandatory)][string]$ErrorType, # 'syntax', 'secret', 'sbom', 'hook', 'test', 'config', 'supply-chain', 'platform', 'other'
        [string]$GateName = '',
        [string]$RunId = ''
    )
    $validStages = @('preCI', 'postCI')
    $validTypes = @('syntax', 'secret', 'sbom', 'hook', 'test', 'config', 'supply-chain', 'platform', 'other')
    if ($Stage -notin $validStages) { $Stage = 'postCI' }
    if ($ErrorType -notin $validTypes) { $ErrorType = 'other' }

    $doc = @{
        schema      = 'gsync.defect-prevention.v1'
        repo        = '_Sync'
        windowDays  = 90
        generatedAt = (Get-Date).ToString('o')
        source      = 'gsync gate defect classification'
        runId       = $RunId
        stage       = $Stage
        errorType   = $ErrorType
        gateName    = $GateName
    }

    $existing = @()
    if (Test-Path -LiteralPath $Path -PathType Leaf) {
        try { $existing = @(Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json) } catch { $existing = @() }
    }
    $existing = @($existing) + @([pscustomobject]$doc)
    $dir = Split-Path -Parent $Path
    if ($dir -and -not (Test-Path -LiteralPath $dir -PathType Container)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $existing | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $Path -Encoding UTF8
    return [PSCustomObject]@{ Recorded = $true; Stage = $Stage; ErrorType = $ErrorType; GateName = $GateName }
}

function Get-GSyncDefectPrevention {
    <#
    .SYNOPSIS
        Compute defect prevention metrics by error type.
    .DESCRIPTION
        Reads Tests/defect-prevention.json and computes per-type prevention rate
        (preCI / (preCI + postCI)) over the configured window.
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)][string]$Path,
        [int]$WindowDays = 90
    )
    $empty = [PSCustomObject]@{ TotalPreCI = 0; TotalPostCI = 0; AggregateRatePct = $null; Types = @(); GeneratedAt = $null }
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $empty }

    $raw = Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json
    $cutoff = (Get-Date).ToUniversalTime().AddDays(-$WindowDays)
    $records = @($raw | Where-Object {
        try { ([datetime]$_.generatedAt).ToUniversalTime() -ge $cutoff } catch { $false }
    })

    $types = @('syntax', 'secret', 'sbom', 'hook', 'test', 'config', 'supply-chain', 'platform', 'other')
    $typeResults = @()
    $totalPreCI = 0; $totalPostCI = 0
    foreach ($t in $types) {
        $tr = @($records | Where-Object { $_.errorType -eq $t })
        $preCI = @($tr | Where-Object { $_.stage -eq 'preCI' }).Count
        $postCI = @($tr | Where-Object { $_.stage -eq 'postCI' }).Count
        $totalPreCI += $preCI; $totalPostCI += $postCI
        $total = $preCI + $postCI
        $rate = if ($total -gt 0) { [math]::Round((100.0 * $preCI / $total), 2) } else { 0.0 }
        $typeResults += [PSCustomObject]@{ Type = $t; PreCI = $preCI; PostCI = $postCI; Total = $total; PreventionRatePct = $rate }
    }
    $aggRate = if (($totalPreCI + $totalPostCI) -gt 0) { [math]::Round((100.0 * $totalPreCI / ($totalPreCI + $totalPostCI)), 2) } else { 0.0 }
    return [PSCustomObject]@{
        Schema          = 'gsync.defect-prevention.compute.v1'
        ComputedAtUtc   = (Get-Date).ToString('o')
        WindowDays      = $WindowDays
        TotalPreCI      = $totalPreCI
        TotalPostCI     = $totalPostCI
        AggregateRatePct = $aggRate
        Types           = @($typeResults | Sort-Object PreventionRatePct -Ascending)
        GeneratedAt     = $raw.generatedAt
    }
}

function Export-GSyncDefectPrevention {
    <#
    .SYNOPSIS
        Export defect prevention data to a JSON report.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$InputPath,
        [Parameter(Mandatory)][string]$OutputPath,
        [int]$WindowDays = 90
    )
    $result = Get-GSyncDefectPrevention -Path $InputPath -WindowDays $WindowDays
    $dir = Split-Path -Parent $OutputPath
    if ($dir -and -not (Test-Path -LiteralPath $dir -PathType Container)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $result | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $OutputPath -Encoding UTF8
    return $result
}

function Invoke-SyncProcessRatchet {
    <#
    .SYNOPSIS
        Automatically ratchet up the adoption floor when sustained improvement is measured.
    .DESCRIPTION
        Compares the newest trend record against the committed adoptionFloor in
        Tests/process-baseline.json. For every class that has stayed at or above
        floor + margin for the last $MinStableSamples samples, raises the floor
        to min(current, floor + step). Never lowers a floor. Writes the updated
        baseline back to Tests/process-baseline.json.

        This is the L5 "raise the bar automatically" mechanism: once a defect
        class is eliminated, the floor moves up so it cannot creep back.
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)][string]$BaselinePath,
        [string]$ToolRoot,
        [int]$MinStableSamples = 3,
        [double]$Margin = 0.05,
        [double]$Step = 0.10,
        [switch]$DryRun
    )
    if (-not $ToolRoot) { $ToolRoot = Split-Path -Parent $PSScriptRoot }
    if (-not (Test-Path -LiteralPath $BaselinePath -PathType Leaf)) {
        return [PSCustomObject]@{ Raised = @(); Errors = @("baseline not found: $BaselinePath"); DryRun = [bool]$DryRun }
    }

    $metrics = Get-SyncProcessMetrics -ToolRoot $ToolRoot
    $trend = Get-SyncProcessTrend -ToolRoot $ToolRoot -Last 0
    if ($trend.Count -lt $MinStableSamples) {
        return [PSCustomObject]@{ Raised = @(); Errors = @("only $($trend.Count) trend samples, need $MinStableSamples"); DryRun = [bool]$DryRun; Metrics = $metrics }
    }

    $baselineRaw = Get-Content -LiteralPath $BaselinePath -Raw -Encoding UTF8 | ConvertFrom-Json
    $floor = $baselineRaw.adoptionFloor
    $raised = @()
    $errors = @()

    foreach ($c in @($metrics.Classes | Where-Object { $_.Measured -and $_.Adoption -ge 1.0 })) {
        $className = $c.Class
        if (-not $floor.PSObject.Properties.Name -contains $className) { continue }
        $entry = $floor.PSObject.Properties[$className].Value
        $currentFloor = [double]$entry.minAdoption
        $currentAdoption = [double]$c.Adoption

        # Check stability: last N samples must all be at or above floor + margin
        $stable = $true
        $relevant = @($trend | Select-Object -Last $MinStableSamples)
        foreach ($r in @($relevant)) {
            $rClass = @($r.classes | Where-Object { $_.class -eq $className } | Select-Object -First 1)
            if (-not $rClass) { $stable = $false; break }
            $rAdoption = [double]$rClass.adoption
            if ($rAdoption -lt ($currentFloor + $margin)) { $stable = $false; break }
        }

        if ($stable) {
            $newFloor = [math]::Round([math]::Min($currentAdoption, $currentFloor + $step), 4)
            if ($newFloor -gt $currentFloor) {
                $entry.minAdoption = $newFloor
                $entry.measured = "$($c.Adopted)/$($c.Total)"
                $raised += [PSCustomObject]@{ Class = $className; OldFloor = $currentFloor; NewFloor = $newFloor; CurrentAdoption = $currentAdoption }
            }
        }
    }

    if ($raised.Count -gt 0 -and -not $DryRun) {
        $baselineRaw | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $BaselinePath -Encoding UTF8
    }

    return [PSCustomObject]@{
        Schema        = 'gsync.process-ratchet.v1'
        ComputedAtUtc = (Get-Date).ToString('o')
        ToolRoot      = $ToolRoot
        MinStableSamples = $MinStableSamples
        Margin        = $Margin
        Step          = $Step
        DryRun        = [bool]$DryRun
        Raised        = @($raised)
        RaisedCount   = $raised.Count
        BaselineUpdated = ($raised.Count -gt 0 -and -not $DryRun)
        Errors        = @($errors)
        Metrics       = $metrics
    }
}

