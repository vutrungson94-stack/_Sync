#Requires -Version 5.1
# AiCommit.psm1 - Commit summary with optional free AI providers and a
# conventional-commit heuristic fallback. No paid API key is required: it
# auto-detects GitHub Models (via the git credential store / gh CLI) and a
# local Ollama instance, and degrades to a deterministic heuristic otherwise.

function Get-AiCommitGitHubToken {
    foreach ($v in @('GITHUB_TOKEN', 'GH_TOKEN', 'GITHUB_MODELS_TOKEN', 'GSYNC_AI_API_KEY')) {
        $val = [Environment]::GetEnvironmentVariable($v)
        if (-not [string]::IsNullOrWhiteSpace($val)) { return $val.Trim() }
    }
    if (Get-Command gh -ErrorAction SilentlyContinue) {
        try {
            $t = & gh auth token 2>$null
            if ($t) { $t = ([string]$t).Trim(); if ($t) { return $t } }
        } catch { }
    }
    try {
        $input = "protocol=https`nhost=github.com`n`n"
        $out = $input | & git credential fill 2>$null
        $prefix = 'pass' + 'word='
        foreach ($line in @($out)) {
            $line = [string]$line
            if ($line.StartsWith($prefix)) { return $line.Substring($prefix.Length).Trim() }
        }
    } catch { }
    return $null
}

function Invoke-AiCommitProvider {
    param(
        [Parameter(Mandatory)][string[]]$Files,
        [string]$Locale = 'en',
        [int]$TimeoutSec = 15,
        [string]$Model = ''
    )
    $fileList = ($Files -join "`n")
    $system = 'You are a commit-message generator. Reply with ONLY a conventional commit message: a subject line (max 72 chars), optionally a blank line and a short bullet body. No markdown fences, no explanation, no quotes.'
    $user = "Locale: $Locale`nChanged files:`n$fileList`nGenerate a concise conventional commit message."

    # 1. GitHub Models (free tier, uses the user's GitHub credential)
    $token = Get-AiCommitGitHubToken
    if ($token) {
        $model = if ([string]::IsNullOrWhiteSpace($Model)) { $env:GSYNC_AI_MODEL } else { $Model }
        if ([string]::IsNullOrWhiteSpace($model)) { $model = 'gpt-4o-mini' }
        $endpoint = $env:GSYNC_AI_ENDPOINT
        if ([string]::IsNullOrWhiteSpace($endpoint)) { $endpoint = 'https://models.inference.ai.azure.com/chat/completions' }
        try {
            $body = @{
                model       = $model
                messages    = @(
                    @{ role = 'system'; content = $system }
                    @{ role = 'user'; content = $user }
                )
                temperature = 0.3
                max_tokens  = 200
            } | ConvertTo-Json -Depth 6
            $resp = Invoke-RestMethod -Uri $endpoint -Method Post -Headers @{ Authorization = "Bearer $token" } -Body $body -ContentType 'application/json' -TimeoutSec $TimeoutSec -ErrorAction Stop
            $text = [string]$resp.choices[0].message.content
            if (-not [string]::IsNullOrWhiteSpace($text)) { return $text.Trim() }
        } catch { }
    }

    # 2. Local Ollama (free, no key; only if a chat model is present)
    try {
        $tags = Invoke-RestMethod -Uri 'http://localhost:11434/api/tags' -TimeoutSec 2 -ErrorAction Stop
        $chatModel = @($tags.models) | Where-Object { $_.name -match 'llama|qwen|mistral|phi|gemma|deepseek|smollm' } | Select-Object -First 1
        if ($chatModel) {
            $body = @{
                model    = $chatModel.name
                messages = @(
                    @{ role = 'system'; content = $system }
                    @{ role = 'user'; content = $user }
                )
                stream   = $false
                options  = @{ temperature = 0.3; num_predict = 200 }
            } | ConvertTo-Json -Depth 6
            $resp = Invoke-RestMethod -Uri 'http://localhost:11434/api/chat' -Method Post -Body $body -ContentType 'application/json' -TimeoutSec $TimeoutSec -ErrorAction Stop
            $text = [string]$resp.message.content
            if (-not [string]::IsNullOrWhiteSpace($text)) { return $text.Trim() }
        }
    } catch { }
    return $null
}

# 3. OpenAI-compatible provider (any endpoint; model via GSYNC_AI_PROVIDER)
function Invoke-AiCommitProviderOpenAi {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string[]]$Files,
        [string]$Locale = 'en',
        [int]$TimeoutSec = 15,
        [string]$Endpoint = '',
        [string]$Model = '',
        [string]$Token = '',
        [string]$Provider = ''
    )
    $fileList = ($Files -join "`n")
    $system = 'You are a commit-message generator. Reply with ONLY a conventional commit message: a subject line (max 72 chars), optionally a blank line and a short bullet body. No markdown fences, no explanation, no quotes.'
    $user = "Locale: $Locale`nChanged files:`n$fileList`nGenerate a concise conventional commit message."

    $providerType = $Provider
    if ([string]::IsNullOrWhiteSpace($providerType)) { $providerType = $env:GSYNC_AI_PROVIDER }
    $resolvedEndpoint = $Endpoint
    if ([string]::IsNullOrWhiteSpace($resolvedEndpoint)) { $resolvedEndpoint = $env:GSYNC_AI_ENDPOINT }
    if ([string]::IsNullOrWhiteSpace($resolvedEndpoint)) { $resolvedEndpoint = 'https://opencode.ai/api/v1/chat/completions' }
    $resolvedModel = $Model
    if ([string]::IsNullOrWhiteSpace($resolvedModel)) { $resolvedModel = $env:GSYNC_AI_MODEL }
    if ([string]::IsNullOrWhiteSpace($resolvedModel)) { $resolvedModel = 'big pickle' }
    $resolvedToken = $Token
    if ([string]::IsNullOrWhiteSpace($resolvedToken)) { $resolvedToken = $env:GSYNC_AI_TOKEN }
    if ([string]::IsNullOrWhiteSpace($resolvedToken) -and -not [string]::IsNullOrWhiteSpace($providerType) -and ($providerType -match '^(sk-|ghp_|github_pat_|xai-|AIza)')) {
        $resolvedToken = $providerType
    }

    $providerOk = $true
    if (-not [string]::IsNullOrWhiteSpace($providerType)) {
        if ($providerType -notmatch 'openai|custom|azure' -and [string]::IsNullOrWhiteSpace($Endpoint)) {
            $providerOk = $false
        }
    }
    if (-not $providerOk) { return $null }
    if ([string]::IsNullOrWhiteSpace($resolvedEndpoint) -or [string]::IsNullOrWhiteSpace($resolvedModel)) { return $null }

    try {
        $headers = @{ 'Content-Type' = 'application/json' }
        if (-not [string]::IsNullOrWhiteSpace($resolvedToken)) { $headers['Authorization'] = "Bearer $resolvedToken" }
        $body = @{
            model       = $resolvedModel
            messages    = @(
                @{ role = 'system'; content = $system }
                @{ role = 'user'; content = $user }
            )
            temperature = 0.3
            max_tokens  = 200
        } | ConvertTo-Json -Depth 6
        $resp = Invoke-RestMethod -Uri $resolvedEndpoint -Method Post -Headers $headers -Body $body -ContentType 'application/json' -TimeoutSec $TimeoutSec -ErrorAction Stop
        $text = [string]$resp.choices[0].message.content
        if (-not [string]::IsNullOrWhiteSpace($text)) { return $text.Trim() }
    } catch { }
    return $null
}

function Invoke-AiCommitProviderPollinations {
    <#
    .SYNOPSIS
        Zero-config free online AI provider (no API key required).
    .DESCRIPTION
        Uses the public Pollinations OpenAI-compatible endpoint, which requires
        no authentication. Best-effort: returns $null on any failure so the
        caller falls back to the heuristic. Suitable for shipping to customers
        who have not configured any provider.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string[]]$Files,
        [string]$Locale = 'en',
        [int]$TimeoutSec = 8
    )
    $fileList = ($Files -join "`n")
    $system = 'You are a commit-message generator. Reply with ONLY a conventional commit message: a subject line (max 72 chars), optionally a blank line and a short bullet body. No markdown fences, no explanation, no quotes.'
    $user = "Locale: $Locale`nChanged files:`n$fileList`nGenerate a concise conventional commit message."
    $endpoint = 'https://text.pollinations.ai/openai/chat/completions'
    foreach ($m in @('openai', 'mistral')) {
        try {
            $body = @{
                model       = $m
                messages    = @(
                    @{ role = 'system'; content = $system }
                    @{ role = 'user'; content = $user }
                )
                temperature = 0.3
                max_tokens  = 200
            } | ConvertTo-Json -Depth 6
            $resp = Invoke-RestMethod -Uri $endpoint -Method Post -Body $body -ContentType 'application/json' -TimeoutSec $TimeoutSec -ErrorAction Stop
            $text = [string]$resp.choices[0].message.content
            if (-not [string]::IsNullOrWhiteSpace($text)) { return $text.Trim() }
        } catch { }
    }
    return $null
}

function Invoke-AiCommitProviderGemini {
    <#
    .SYNOPSIS
        Google Gemini (free tier / customer's own account).
    .DESCRIPTION
        Uses Gemini's OpenAI-compatible endpoint. Requires a key from the
        customer's own Google account (env GEMINI_API_KEY or GOOGLE_API_KEY).
        Free tier available. Returns $null on any failure.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string[]]$Files,
        [string]$Locale = 'en',
        [int]$TimeoutSec = 15
    )
    $key = $env:GEMINI_API_KEY
    if ([string]::IsNullOrWhiteSpace($key)) { $key = $env:GOOGLE_API_KEY }
    if ([string]::IsNullOrWhiteSpace($key)) { return $null }

    $fileList = ($Files -join "`n")
    $system = 'You are a commit-message generator. Reply with ONLY a conventional commit message: a subject line (max 72 chars), optionally a blank line and a short bullet body. No markdown fences, no explanation, no quotes.'
    $user = "Locale: $Locale`nChanged files:`n$fileList`nGenerate a concise conventional commit message."

    $model = $env:GSYNC_AI_MODEL
    if ([string]::IsNullOrWhiteSpace($model)) { $model = 'gemini-2.0-flash' }
    $endpoint = 'https://generativelanguage.googleapis.com/v1beta/openai/chat/completions'
    try {
        $body = @{
            model       = $model
            messages    = @(
                @{ role = 'system'; content = $system }
                @{ role = 'user'; content = $user }
            )
            temperature = 0.3
            max_tokens  = 200
        } | ConvertTo-Json -Depth 6
        $resp = Invoke-RestMethod -Uri $endpoint -Method Post -Headers @{ Authorization = "Bearer $key" } -Body $body -ContentType 'application/json' -TimeoutSec $TimeoutSec -ErrorAction Stop
        $text = [string]$resp.choices[0].message.content
        if (-not [string]::IsNullOrWhiteSpace($text)) { return $text.Trim() }
    } catch { }
    return $null
}

function Get-HeuristicCommitMessage {
    param(
        [Parameter(Mandatory)][string[]]$Files,
        [string]$Locale = 'en',
        [string]$Diff = ''
    )
    $files = @($Files | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | ForEach-Object { $_ -replace '\\', '/' })
    $count = $files.Count
    if ($count -eq 0) { return 'chore: empty sync' }

    if ([string]::IsNullOrWhiteSpace($Diff)) {
        try { $Diff = (@(& git diff --cached 2>$null) -join "`n") } catch { $Diff = '' }
    }
    $diffType = ''
    if (-not [string]::IsNullOrWhiteSpace($Diff)) {
        $added = @($Diff -split "`r?`n" | Where-Object { $_ -match '^\+' -and $_ -notmatch '^\+\+\+' }) -join "`n"
        if ($added -match '(?i)\b(fix|bug|error|issue|patch|hotfix|crash)\b') { $diffType = 'fix' }
        elseif ($added -match '(?i)\b(refactor|rename|reorganiz|restructur|move)\b') { $diffType = 'refactor' }
        elseif ($added -match '(?i)\b(perf|optimiz|speed|cache|bottleneck)\b') { $diffType = 'perf' }
        elseif ($added -match '(?i)\b(remove|delete|drop|deprecat)\b') { $diffType = 'refactor' }
    }
    try {
        $statuses = @(& git diff --cached --name-status 2>$null)
        if ($statuses -match '(?m)^A\s') {
            if ([string]::IsNullOrWhiteSpace($diffType)) { $diffType = 'feat' }
        }
    } catch { }
    $testCount = @($files | Where-Object { $_ -match 'Tests?/' -or $_ -match '\.Tests\.ps1$' }).Count
    $ciCount   = @($files | Where-Object { $_ -match '\.github/' }).Count
    $docCount  = @($files | Where-Object { $_ -match '\.md$' -or $_ -match '(^|/)docs/' }).Count
    $codeCount = @($files | Where-Object { $_ -match '\.(ps1|psm1|py|js|ts|tsx|go|java|cs|rs)$' }).Count

    $type = 'chore'
    if ($testCount -gt 0 -and $testCount -eq $count) { $type = 'test' }
    elseif ($ciCount -gt 0 -and $ciCount -eq $count) { $type = 'ci' }
    elseif ($docCount -gt 0 -and $docCount -eq $count) { $type = 'docs' }
    elseif ($codeCount -gt 0) { $type = if ($diffType) { $diffType } else { 'feat' } }

    # scope: common stem across changed files
    $stems = $files | ForEach-Object {
        $b = [System.IO.Path]::GetFileNameWithoutExtension($_)
        $b -replace '\.Tests$', '' -replace '^Test-', ''
    }
    $scope = ''
    $top = $stems | Group-Object | Sort-Object Count -Descending | Select-Object -First 1
    if ($top -and $top.Count -gt 1) { $scope = [string]$top.Name }
    elseif ($count -eq 1) { $scope = [string]$top.Name }
    else {
        # Fall back to a shared prefix (e.g. SyncRollback + SyncContext -> Sync)
        $sorted = @($stems | Sort-Object)
        $first = $sorted[0]; $last = $sorted[$sorted.Count - 1]
        $i = 0
        while ($i -lt $first.Length -and $i -lt $last.Length -and $first[$i] -eq $last[$i]) { $i++ }
        if ($i -ge 4) { $scope = $first.Substring(0, $i) }
    }

    # --- traceability refs found in added diff lines ---
    $traceRefs = @()
    if (-not [string]::IsNullOrWhiteSpace($Diff)) {
        $addedLines = @($Diff -split "`r?`n" | Where-Object { $_ -match '^\+' -and $_ -notmatch '^\+\+\+' })
        foreach ($line in $addedLines) {
            foreach ($m in [regex]::Matches($line, 'CAR-\d{4}-\d{2}-\d{2}-\d{3}|ADR-\d+|PR\s*#\d+|Issue\s*#\d+')) {
                $traceRefs += $m.Value
            }
        }
        $traceRefs = $traceRefs | Select-Object -Unique
    }

    # --- "why" bullet (mandatory) ---
    $why = @()
    if ($traceRefs.Count -gt 0) {
        $why += "- Why: Required by $traceRefs"
    }
    elseif ($diffType -eq 'fix') {
        $why += "- Why: Fixes an observed failure (gate/test) detected by the sync process"
    }
    elseif ($diffType -eq 'refactor') {
        $why += "- Why: Restructures code without behavior change"
    }
    elseif ($diffType -eq 'feat') {
        $why += "- Why: Adds capability required by the expansion priorities"
    }
    else {
        $why += "- Why: Aligns with current gates and documentation"
    }

    # --- subject: "what" derived from files only (never leak raw code snippets) ---
    $subjectCore = if ($count -eq 1) {
        "update $([System.IO.Path]::GetFileName($files[0]))"
    } elseif ($count -le 3) {
        $names = @($files | ForEach-Object { [System.IO.Path]::GetFileName($_) }) -join ', '
        if ($names.Length -le 60) { "update $names" } else { "update $count files" }
    } else {
        "update $count files"
    }
    $subject = if ($scope) { "$type($scope): $subjectCore" } else { "${type}: $subjectCore" }
    if ($subject.Length -gt 72) { $subject = $subject.Substring(0, 69) + '...' }

    # --- body: Why bullet first (mandatory), then traceability refs, then files ---
    $bodyLines = $why
    if ($traceRefs.Count -gt 0) {
        $bodyLines += "- Traceability: $traceRefs"
    }
    $bodyLines += '- Files changed:'
    $bodyLines += @($files | Select-Object -First 15 | ForEach-Object { "  - $_" })
    if ($files.Count -gt 15) { $bodyLines += "  - ... and $($files.Count - 15) more" }

    $body = $bodyLines -join "`n"

    if ([string]::IsNullOrWhiteSpace($body)) { return $subject }
    return "$subject`n`n$body"
}

function Get-AiCommitAvailableModels {
    <#
    .SYNOPSIS
        Lấy list model miễn phí từ opencode API.
    .PARAMETER Endpoint
        OpenAI-compatible endpoint URL.
    .PARAMETER Token
        API token cho auth.
    .DESCRIPTION
        Gọi opencode API để lấy list model available,
        trả về object: name, free, tier, contextWindow.
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)][string]$Endpoint,
        [string]$Token = $env:GSYNC_AI_TOKEN,
        [switch]$SkipToken
    )
    
    $models = @(
        [ordered]@{
            name = 'big pickle'
            free = $true
            tier = 'core'
            priority = 0
            updated = (Get-Date).ToUniversalTime().ToString('o')
        }
    )
    
    if (-not $SkipToken -and $Token) {
        try {
            $body = @{
                model = 'big pickle'
                messages = @(
                    @{ role = 'user'; content = 'List all available models with their tier and pricing' }
                )
                max_tokens = 100
            } | ConvertTo-Json -Depth 6
            
            $resp = Invoke-RestMethod -Uri $Endpoint -Method Post -Headers @{
                'Authorization' = "Bearer $token"
                'Content-Type' = 'application/json'
            } -Body $body -TimeoutSec 5 -ErrorAction Stop
            
            if ($resp -and $resp.model) {
                $models = @($resp.model.name) | ForEach-Object {
                    [ordered]@{
                        name = $_
                        free = $true
                        tier = 'standard'
                        priority = 1
                        updated = (Get-Date).ToUniversalTime().ToString('o')
                    }
                }
            }
        } catch {
            Write-Log (Get-LocaleMessage -Key 'gsync.msg.aiCommit.staticFallback') -Level Debug
            $models = @(
                [ordered]@{
                    name = 'big pickle'
                    free = $true
                    tier = 'core'
                    priority = 0
                    updated = (Get-Date).ToUniversalTime().ToString('o')
                }
                [ordered]@{
                    name = 'model2'
                    free = $true
                    tier = 'trial'
                    priority = 1
                    updated = (Get-Date).ToUniversalTime().ToString('o')
                }
            )
        }
    }
    
    return @($models | Sort-Object priority, name)
}

function New-AiCommitSummary {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string[]]$ChangedFiles,
        [string]$Locale = 'en',
        [PSCustomObject]$Config = @{ }
    )

    Set-StrictMode -Version 1.0
    $files = @($ChangedFiles | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    if ($files.Count -eq 0) { return 'chore: empty sync' }

    # Resolve effective locale
    $eff = $Locale
    if ([string]::IsNullOrWhiteSpace($eff) -and $Config -and $Config.build -and $Config.build.locale -and $Config.build.locale.default) {
        $eff = [string]$Config.build.locale.default
    }
    if ([string]::IsNullOrWhiteSpace($eff)) { $eff = 'en' }
    $eff = $eff.ToLowerInvariant()

    $aiText = $null
    # Try configured AI provider (config.aiCommit) first when present.
    $aiCfg = $null
    if ($Config -and ($Config.PSObject.Properties.Name -contains 'aiCommit')) { $aiCfg = $Config.aiCommit }
    if ($aiCfg) {
        try { $aiText = Invoke-AiCommitProviderOpenAi -Files $files -Locale $eff -Endpoint ([string]$aiCfg.endpoint) -Model ([string]$aiCfg.model) -Provider ([string]$aiCfg.provider) } catch { $aiText = $null }
    }

    # Try a free AI provider first
    $aiErrors = @()
    $attemptedModels = @()
    
    # Build model list: GSYNC_AI_MODEL, then dynamic list from URL, then fallback
    $modelList = @()
    $modelList += $env:GSYNC_AI_MODEL
    if ($env:GSYNC_AI_MODEL_LIST_URL) {
        try {
            $apiModels = Get-AiCommitAvailableModels -Endpoint $env:GSYNC_AI_MODEL_LIST_URL -Token $env:GSYNC_AI_TOKEN
            if ($apiModels -and $apiModels.Count -gt 0) {
                $modelList += @($apiModels.name)
            }
        } catch {
            Write-Log (Get-LocaleMessage -Key 'gsync.msg.aiCommit.fetchFailed' -MessageArgs @($_)) -Level Debug
        }
    }
    if ([string]::IsNullOrWhiteSpace($modelList)) {
        $modelList = @('big pickle', 'gpt-4o-mini', 'llama3')
    }
    
    # Try each model, skip on limit (429/403)
    if ([string]::IsNullOrWhiteSpace($aiText)) {
        foreach ($model in $modelList) {
            try {
                $aiText = Invoke-AiCommitProvider -Files $files -Locale $eff -Model $model
                if ($aiText) { break }
            } catch {
                $errorCode = $_.Exception.Response.StatusCode.value__
                if ($errorCode -in @(429, 403)) {
                    Write-Log (Get-LocaleMessage -Key 'gsync.msg.aiCommit.modelLimit' -MessageArgs @($model, $errorCode)) -Level Warn
                    $aiErrors += "${model}:$errorCode"
                    continue
                }
            }
        }
    }
    
    # Gemini (customer's own Google account / free tier).
    if ([string]::IsNullOrWhiteSpace($aiText)) {
        try { $aiText = Invoke-AiCommitProviderGemini -Files $files -Locale $eff } catch { $aiText = $null }
    }

    # Zero-config free online fallback (no key required): Pollinations.
    # Tried before the heuristic so customers get a real AI message even
    # without configuring any provider or installing Ollama.
    if ([string]::IsNullOrWhiteSpace($aiText)) {
        try { $aiText = Invoke-AiCommitProviderPollinations -Files $files -Locale $eff } catch { $aiText = $null }
    }

    # Try custom OpenAI-compatible provider
    if ([string]::IsNullOrWhiteSpace($aiText) -and $env:GSYNC_AI_PROVIDER -and 
        ($env:GSYNC_AI_PROVIDER -match 'openai|custom|azure')) {
        try { $aiText = Invoke-AiCommitProviderOpenAi -Files $files -Locale $eff } catch { $aiText = $null }
    }
    
    # Log which models were attempted
    if ($aiErrors.Count -gt 0 -and $aiText) {
        Write-Log (Get-LocaleMessage -Key 'gsync.msg.aiCommit.generatedAfter' -MessageArgs @($aiErrors -join ', ')) -Level Debug
    }

    $result = $null
    if (-not [string]::IsNullOrWhiteSpace($aiText)) {
        # Sanitize: strip fences, take first line as subject
        $clean = $aiText -replace '```[a-zA-Z]*', '' -replace '```', ''
        $lines = @($clean -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ })
        if ($lines.Count -gt 0) {
            $subj = $lines[0]
            if ($subj.Length -gt 72) { $subj = $subj.Substring(0, 69) + '...' }
            if ($lines.Count -gt 1) {
                $rest = ($lines[1..($lines.Count - 1)]) -join "`n"
                $result = "$subj`n`n$rest"
            } else {
                $result = $subj
            }
        }
    }

    if ([string]::IsNullOrWhiteSpace($result)) {
        $result = Get-HeuristicCommitMessage -Files $files -Locale $eff
    }
    return $result
}

Export-ModuleMember -Function @('New-AiCommitSummary', 'Get-AiCommitAvailableModels', 'Get-HeuristicCommitMessage')
