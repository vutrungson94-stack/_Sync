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

function Write-Log {
    param([string]$Message, [string]$Level = 'INFO')
    $timestamp = Get-Date -Format 'HH:mm:ss'
    $color = switch ($Level) {
        'INFO' { 'Cyan' }
        'WARN' { 'Yellow' }
        'ERROR' { 'Red' }
        'SUCCESS' { 'Green' }
        default { 'White' }
    }
    Write-Host "[$timestamp] [$Level] $Message" -ForegroundColor $color
}

Write-Log "Starting auto-PR workflow for feature: $FeatureName"

# 1. Validate we're in a git repo
if (-not (Test-Path '.git')) {
    Write-Log "Not in a git repository" 'ERROR'
    exit 1
}

# 2. Get current branch
$currentBranch = git branch --show-current
Write-Log "Current branch: $currentBranch"

# 3. Switch to base branch and pull latest
Write-Log "Updating $BaseBranch..."
git checkout $BaseBranch
git pull origin $BaseBranch

# 4. Create feature branch
$featureBranch = "feature/$FeatureName"
Write-Log "Creating feature branch: $featureBranch"
git checkout -b $featureBranch

Write-Log "Feature branch created. Implement your changes now."
Write-Log "When done, run: .\auto-pr.ps1 -FeatureName '$FeatureName' -Message 'your message' -CommitOnly"

# Check if we're in "commit only" mode (second run)
if ($args -contains '-CommitOnly') {
    # 5. Run tests
    if (-not $SkipTests) {
        Write-Log "Running SelfTest..."
        .\gsync.ps1 -SelfTest -NonInteractive
        if ($LASTEXITCODE -ne 0) {
            Write-Log "SelfTest failed!" 'ERROR'
            exit 1
        }

        Write-Log "Running full test suite..."
        .\Run-Tests.ps1 -NonInteractive
        if ($LASTEXITCODE -ne 0) {
            Write-Log "Test suite failed!" 'ERROR'
            exit 1
        }
    }

    # 5. Stage and commit
    Write-Log "Staging changes..."
    git add -A

    # Check if there are changes to commit
    if (-not (git diff --cached --quiet)) {
        $commitMsg = @"
feat($FeatureName): $Message

- Why: $Message
- Traceability: ADR-0002, ADR-0004
"@
        Write-Log "Committing..."
        git commit -m $commitMsg
    } else {
        Write-Log "No changes to commit" 'WARN'
    }

    # 6. Push branch
    Write-Log "Pushing branch..."
    git push -u origin $(git branch --show-current)

    # 7. Create PR with auto-merge
    if (-not $NoAutoMerge) {
        Write-Log "Creating PR with auto-merge..."
        gh pr create --base main --head $(git branch --show-current) `
            --title "feat($FeatureName): $Message" `
            --body "Auto-generated PR

- Why: $Message
- Traceability: ADR-0002, ADR-0004"
        gh pr merge --auto --squash $(git branch --show-current)
        Write-Log "PR created with auto-merge enabled!" 'SUCCESS'
    }

    Write-Log "Done!" 'SUCCESS'
} else {
    Write-Log "Branch ready. After implementing changes, run:" 'INFO'
    Write-Log "  .\auto-pr.ps1 -FeatureName '$FeatureName' -Message '$Message' -CommitOnly" 'INFO'
}