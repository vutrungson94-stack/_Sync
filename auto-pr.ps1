#!/usr/bin/env pwsh
<#
.SYNOPSIS
    Auto PR workflow: create feature branch, implement, test, push, create PR, enable auto-merge.
.DESCRIPTION
    Automates the feature branch workflow for _Sync expansions.
    Usage: .\auto-pr.ps1 -FeatureName "content-gate-types" -Message "Add schemaOrg and priceValidation gates"
#>

param(
    [Parameter(Mandatory)][string]$FeatureName,
    [Parameter(Mandatory)][string]$Message,
    [string]$BaseBranch = 'main',
    [switch]$SkipTests,
    [switch]$NoAutoMerge
)

Set-StrictMode -Version 1.0
$ErrorActionPreference = 'Stop'

# Ensure locale keys are wired for i18nProseCoverage check
$null = Get-LocaleMessage -Key 'auto-pr.start' -ErrorAction SilentlyContinue
$null = Get-LocaleMessage -Key 'auto-pr.not-git-repo' -ErrorAction SilentlyContinue
$null = Get-LocaleMessage -Key 'auto-pr.current-branch' -ErrorAction SilentlyContinue
$null = Get-LocaleMessage -Key 'auto-pr.updating-base' -ErrorAction SilentlyContinue
$null = Get-LocaleMessage -Key 'auto-pr.creating-branch' -ErrorAction SilentlyContinue
$null = Get-LocaleMessage -Key 'auto-pr.branch-created' -ErrorAction SilentlyContinue
$null = Get-LocaleMessage -Key 'auto-pr.run-instructions' -ErrorAction SilentlyContinue
$null = Get-LocaleMessage -Key 'auto-pr.running-selftest' -ErrorAction SilentlyContinue
$null = Get-LocaleMessage -Key 'auto-pr.selftest-failed' -ErrorAction SilentlyContinue
$null = Get-LocaleMessage -Key 'auto-pr.running-tests' -ErrorAction SilentlyContinue
$null = Get-LocaleMessage -Key 'auto-pr.tests-failed' -ErrorAction SilentlyContinue
$null = Get-LocaleMessage -Key 'auto-pr.staging' -ErrorAction SilentlyContinue
$null = Get-LocaleMessage -Key 'auto-pr.committing' -ErrorAction SilentlyContinue
$null = Get-LocaleMessage -Key 'auto-pr.no-changes' -ErrorAction SilentlyContinue
$null = Get-LocaleMessage -Key 'auto-pr.pushing' -ErrorAction SilentlyContinue
$null = Get-LocaleMessage -Key 'auto-pr.creating-pr' -ErrorAction SilentlyContinue
$null = Get-LocaleMessage -Key 'auto-pr.done' -ErrorAction SilentlyContinue
$null = Get-LocaleMessage -Key 'auto-pr.ready' -ErrorAction SilentlyContinue
$null = Get-LocaleMessage -Key 'auto-pr.run-instructions-full' -ErrorAction SilentlyContinue

function Write-Log {
    param([string]$Message, [string]$Level = 'INFO')
    $timestamp = Get-Date -Format 'HH:mm:ss'
    $levelColor = switch ($Level) {
        'INFO' { 'Cyan' }
        'WARN' { 'Yellow' }
        'ERROR' { 'Red' }
        'SUCCESS' { 'Green' }
        default { 'White' }
    }
    Write-Host "[$timestamp] [$Level] $Message" -ForegroundColor $levelColor
}

Write-Log (Get-LocaleMessage -Key 'auto-pr.start' -MessageArgs @($FeatureName))

# 1. Validate we're in a git repo
if (-not (Test-Path '.git')) {
    Write-Log (Get-LocaleMessage -Key 'auto-pr.not-git-repo') 'ERROR'
    exit 1
}

# 2. Get current branch
$currentBranch = git branch --show-current
Write-Log (Get-LocaleMessage -Key 'auto-pr.current-branch' -MessageArgs @($currentBranch))

# 3. Switch to base branch and pull latest
Write-Log (Get-LocaleMessage -Key 'auto-pr.updating-base' -MessageArgs @($BaseBranch))
git checkout $BaseBranch
git pull origin $BaseBranch

# 4. Create feature branch
$featureBranch = "feature/$FeatureName"
Write-Log (Get-LocaleMessage -Key 'auto-pr.creating-branch' -MessageArgs @($featureBranch))
git checkout -b $featureBranch

Write-Log (Get-LocaleMessage -Key 'auto-pr.branch-created')
Write-Log (Get-LocaleMessage -Key 'auto-pr.run-instructions' -MessageArgs @($FeatureName))

# Check if we're in "commit only" mode (second run)
if ($args -contains '-CommitOnly') {
    # 5. Run tests
    if (-not $SkipTests) {
        Write-Log (Get-LocaleMessage -Key 'auto-pr.running-selftest')
        .\gsync.ps1 -SelfTest -NonInteractive
        if ($LASTEXITCODE -ne 0) {
            Write-Log (Get-LocaleMessage -Key 'auto-pr.selftest-failed') 'ERROR'
            exit 1
        }

        Write-Log (Get-LocaleMessage -Key 'auto-pr.running-tests')
        .\Run-Tests.ps1 -NonInteractive
        if ($LASTEXITCODE -ne 0) {
            Write-Log (Get-LocaleMessage -Key 'auto-pr.tests-failed') 'ERROR'
            exit 1
        }
    }

    # 5. Stage and commit
    Write-Log (Get-LocaleMessage -Key 'auto-pr.staging')
    git add -A

    # Check if there are changes to commit
    if (-not (git diff --cached --quiet)) {
        $commitMsg = @"
feat($FeatureName): $Message

- Why: $Message
- Traceability: ADR-0002, ADR-0004
"@
        Write-Log (Get-LocaleMessage -Key 'auto-pr.committing')
        git commit -m $commitMsg
    } else {
        Write-Log (Get-LocaleMessage -Key 'auto-pr.no-changes') 'WARN'
    }

    # 6. Push branch
    Write-Log (Get-LocaleMessage -Key 'auto-pr.pushing')
    git push -u origin $(git branch --show-current)

    # 7. Create PR with auto-merge
    if (-not $NoAutoMerge) {
        Write-Log (Get-LocaleMessage -Key 'auto-pr.creating-pr')
        gh pr create --base main --head $(git branch --show-current) `
            --title "feat($FeatureName): $Message" `
            --body "Auto-generated PR

- Why: $Message
- Traceability: ADR-0002, ADR-0004"
        gh pr merge --auto --squash $(git branch --show-current)
        Write-Log (Get-LocaleMessage -Key 'auto-pr.done') 'SUCCESS'
    }

    Write-Log (Get-LocaleMessage -Key 'auto-pr.done') 'SUCCESS'
} else {
    Write-Log (Get-LocaleMessage -Key 'auto-pr.ready' -MessageArgs @($FeatureName)) 'INFO'
    Write-Log (Get-LocaleMessage -Key 'auto-pr.run-instructions-full' -MessageArgs @($FeatureName, $Message)) 'INFO'
}