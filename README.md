# gsync — Git Sync VIP PRO

A portable, cross-platform Git synchronization tool written in PowerShell.
Works on Windows, Linux, and macOS with PowerShell 5.1+ / pwsh 7+.

## Features

- **Safe sync**: automatic `.gitignore` protection, sensitive file detection, artifact unstaging
- **Conflict handling**: detects and helps resolve rebase/merge/cherry-pick conflicts
- **State recovery**: remembers interrupted operations (commit without push) and resumes them
- **Retry with exponential backoff**: fetch/pull/push retry with smart delays
- **SSH key management**: loads SSH keys with proper permission checks
- **SSL verification**: detects certificate issues, custom CA bundles, Schannel backend
- **Large file detection**: warns about files > threshold (default: 90MB)
- **Webhook notifications**: supports custom webhook URLs for success/failure
- **Dry-run mode**: preview changes without making them
- **CI/CD ready**: `-Yes`, `-No`, `-NonInteractive`, `-LogLevel Debug` flags for automation
- **Portable**: zero dependencies beyond git and PowerShell — copy `_Sync/` anywhere
- **Enterprise adapters**: Auth, Audit, Secrets, Licensing, Tenancy, API (opt-in via `enterprise.enabled`)
- **Content gate**: license-header + syntax + SBOM + provenance checks before push
- **Process metrics**: adoption floors, change-failure by type, defect prevention, SLO
- **Pre-commit / pre-push / post-commit hooks**: auto-installed from `git.hooks.enabled`
- **Multi-language plugins**: Cpp, Csharp, Dotnet, Go, Java, Kotlin, Node, Php, Python, Ruby, Rust
- **Sync steps**: sync-healthcheck, sync-remote-check, sync-precommit-check, sync-validate-baseline, sync-audit, sync-security-scan, sync-dependency-audit, sync-performance-check, sync-compliance-audit (per-step phase, `steps.failOnError` opt-in)
- **Locales**: de, en, es, fr, ja, ko, vi, zh (key parity 1.0)
- **Multi-repo scale**: runspace pool (hàng trăm repo), state sharding, event-log rotation
- **CI hardening**: PS 5.1 BOM guard, auto-PR tự động, cancel-in-progress false
- **Metrics file export**: `Export-SyncMetricsFile` (JSONL bền vững, gộp nhiều worker)

## Quick Start

```powershell
# Normal run (with prompts)
.\_Sync\gsync.ps1

# Auto-confirm all prompts (CI/CD)
.\_Sync\gsync.ps1 -Yes

# Dry run (preview only)
.\_Sync\gsync.ps1 -DryRun

# Debug logging
.\_Sync\gsync.ps1 -LogLevel Debug

# Self-test (all gates)
.\_Sync\gsync.ps1 -SelfTest
```

## Parameters

| Parameter       | Description                                          |
|-----------------|------------------------------------------------------|
| `-NonInteractive` | Use defaults for all prompts, no questions          |
| `-Yes`            | Auto "yes" to all prompts (CI/CD mode)              |
| `-No`             | Auto "no" to all prompts (dry-run)                  |
| `-DryRun`         | Preview changes, no files modified                  |
| `-ConfigPath`     | Custom config JSON path (default: `gsync.config.json`) |
| `-RepoUrl`        | Clone/init repository from this URL                 |
| `-RemoteName`     | Git remote name (default: `origin`)                 |
| `-LogLevel`       | Logging: `Error`, `Warn`, `Info`, `Debug`           |
| `-CommitMessage`  | Use this commit message instead of AI/heuristic (skips prompt) |
| `-SelfTest`       | Run all self-test gates and exit                    |
| `-CreateSnapshot` | Take a working-tree snapshot before commit (opt-in) |

## Running From a Parent Folder
Do not run `gsync` from a folder that only contains `_Build`, `_Sync`, and `_Tests`.
Point it at the project directory instead:

```powershell
.\_Sync\gsync.ps1 -Project "C:\path\to\project" -Yes
```

## Team Workflow
1. Pull first: `gsync`
2. Make small changes and run tests.
3. Preview: `gsync -DryRun`
4. Sync: `gsync`
5. If a conflict stops the run, resolve it manually, then run `gsync` again.
6. Push incomplete work to a feature branch, not `main`.

## Troubleshooting
- `Workspace root` error: you are running from a folder that only holds the platform tools.
- Stash conflict: the stash entry is preserved; resolve conflicts, then run `gsync` again.
- Missing config sections: copy `version`, `logging`, `security`, `git`, `steps`, `deploy`, `alerting`, `enterprise`, `crossProject`, `slo`, `contentGate`, `precommit`, `contentGate` from a valid config.

## Configuration

Default config is auto-created at `gsync.config.json` in the project root. Key sections:

```json
{
  "git": {
    "remoteName": "origin",
    "minVersion": "2.0",
    "retryCount": 3,
    "hooks": {
      "enabled": true,
      "types": ["pre-commit", "pre-push", "post-commit"]
    }
  },
  "plugins": {
    "enabled": true,
    "executeLanguagePlugins": false,
    "pluginPaths": [],
    "failurePolicy": "continue",
    "isolation": "none"
  },
  "hooks": {
    "preCommit": [],
    "postCommit": [],
    "prePush": [],
    "postPush": [],
    "scripts": {},
    "commands": {}
  },
  "contentGate": {
    "enabled": true,
    "gateTypes": [],
    "textExtensions": [".ps1", ".psm1", ".js", ".ts", ".py", ".java", ".cpp", ".hpp", ".cs", ".go", ".rs"]
  },
  "deploy": {
    "enabled": true,
    "targets": [
      { "name": "notify-on-sync", "type": "notify", "message": "gsync sync completed", "status": "success", "onFailure": "continue" },
      { "name": "http-webhook", "type": "http", "url": "https://webhook.example.com/sync", "method": "POST", "onFailure": "continue" },
      { "name": "ssh-prod", "type": "ssh", "host": "prod.example.com", "port": 22, "command": "systemctl restart gsync-service", "onFailure": "continue" }
    ]
  },
  "alerting": {
    "enabled": true,
    "channels": [
      { "name": "discord-sync", "type": "discord", "enabled": true }
    ]
  },
  "steps": {
    "enabled": true,
    "failOnError": false,
    "paths": [
      { "path": "Steps/sync-healthcheck.ps1", "phase": "pre-sync" },
      { "path": "Steps/sync-remote-check.ps1", "phase": "pre-sync" },
      { "path": "Steps/sync-precommit-check.ps1", "phase": "pre-commit" },
      { "path": "Steps/sync-validate-baseline.ps1", "phase": "post-sync" },
      { "path": "Steps/sync-audit.ps1", "phase": "post-sync" }
    ],
    "phase": "post-sync"
  },
  "crossProject": {
    "enabled": true,
    "projects": ["../_Tests"]
  },
  "slo": {
    "enabled": true,
    "deploymentFrequency": { "enabled": true, "minDeploymentsPerWindow": 1, "windowDays": 7 }
  },
  "enterprise": {
    "enabled": true,
    "auth": { "provider": "env" },
    "audit": { "enabled": true, "store": "file", "path": "logs/enterprise-audit.jsonl" },
    "secrets": { "provider": "env" },
    "licensing": { "provider": "local" },
    "rbac": { "enabled": false, "role": "operator" },
    "tenancy": { "enabled": true },
    "api": { "enabled": true, "bind": "127.0.0.1", "port": 8080 }
  },
  "precommit": { "enabled": true, "maxFileSizeMB": 50 }
}
```

## Extensibility

All extension seams are live and tested (see `Docs/EXPANSION-PLAYBOOK.md` section 7 and ADR-0007):

- **Plugins**: `plugins.enabled` master switch; `plugins.executeLanguagePlugins` opts Flat plugins into live build/test/lint; external roots via `plugins.pluginPaths`.
- **Steps**: per-step `phase` (`pre-sync` … `post-push`), `Context` or `Root` contract, `steps.failOnError`.
- **Deploy targets**: drop `Modules/DeployTargets.<Type>.psm1` exporting `Invoke-DeployTarget`.
- **Content gate**: `contentGate.gateTypes` runs in pre-push.
- **Pipeline**: `Register-SyncPipelineHandler -Phase pre-commit -Name ... -Handler ...` (`Core/SyncPipeline.psm1`).
- **Hooks**: `hooks.scripts.<phase>` and `hooks.commands.<phase>`.
- **Enterprise**: `Get-EnterpriseAdapters` / `Import-EnterpriseAdapters -IncludeOptional`; external path via `GSYNC_ENTERPRISE_ADAPTER_PATH`.
- **Multi-repo**: `multiRepo.repoOverrides.<repo>` (steps/plugins/deploy/contentGate/hooks qua overlay).
- **P3**: custom pipeline/step phase; `contentGate.gatePaths` + `ContentGates.<Type>.psm1`; `deploy.targetPaths`; `plugins.isolationTimeoutSec`; Core module auto-discovery.
- **P4**: `Get-GSyncToolRoot`; `enterprise.adapterPath`.
- **P6**: config-driven API routes (`enterprise.api.routes`, `Invoke-ApiRoute`).
- **P7**: real `HttpListener` (`Start-ApiServer -Start`, `Stop-ApiServer`).
- **P8**: file-backed queue (`QueueProvider.psm1`, `enterprise.queue`).
- **P9**: sharded coverage + merge (`Run-Tests.ps1 -Shard`, `Tests/Merge-Coverage.ps1`).
- **P10**: API bearer auth (`enterprise.api.requireAuth`, `GSYNC_API_TOKEN`, constant-time compare).
- **P11**: API body/rate limits (`maxBodyBytes`, `rateLimitPerMinute`, 413/429).

## Directory Structure

```
_Sync/
├── gsync.ps1              # Entry point
├── gsync.module.psm1      # Main module (orchestrator)
├── gsync.config.json      # Runtime configuration
├── gsync.config.schema.json   # JSON schema for config validation
├── Modules/               # 42 modules (all imported, 0 orphan)
│   ├── Alerting.psm1      # outbound notification (webhook/slack/teams/email/discord)
│   ├── ContentGate.psm1   # license-header + syntax gate
│   ├── DeployTargets.psm1 # script/http/ssh/notify targets
│   ├── EnterpriseBridge.psm1   # RBAC + audit adapter
│   ├── ProcessMetrics.psm1   # adoption floors, defect prevention, ratchet
│   ├── ProcessControl.psm1   # incident feed, p-chart, SLO
│   ├── CrossProject.psm1   # report-only cross-project adoption
│   ├── PluginRegistry.psm1   # flat + prefixed plugin contracts
│   ├── SupplyChain.psm1    # CycloneDX 1.5 SBOM
│   └── ... (34 more)
├── Plugins/               # 14 plugins (3 transport / 11 language)
│   ├── Cpp/Cpp.psm1
│   ├── Csharp/Csharp.psm1
│   ├── Dotnet.psm1
│   ├── Go.psm1
│   ├── Java/Java.psm1
│   ├── Kotlin/Kotlin.psm1
│   ├── Node.psm1
│   ├── Php.psm1
│   ├── Python.psm1
│   ├── Ruby/Ruby.psm1
│   └── Rust/Rust.psm1
├── Steps/                 # 10 step scripts (per-step phase)
│   ├── sync-precommit-check.ps1
│   ├── sync-healthcheck.ps1
│   ├── sync-remote-check.ps1
│   ├── sync-validate-baseline.ps1
│   └── sync-audit.ps1
├── Locales/               # 8 locales (de, en, es, fr, ja, ko, vi, zh)
├── Enterprise/            # 6 adapters + 6 contracts (Auth, Audit, Secrets, Licensing, Tenancy, API)
├── Tools/                 # Check-Bom.ps1 (BOM guard)
├── Tests/                 # 65 test files, 447 passed, 1 skipped
├── .github/workflows/gsync.yml   # CI matrix (10 jobs)
├── README.md
├── Sync.psd1
└── PSScriptAnalyzerSettings.psd1
```

## Verification

```powershell
# Full self-test (all gates)
.\_Sync\gsync.ps1 -SelfTest

# Full Pester suite
.\_Sync\Run-Tests.ps1
```
