# ADR-0007: Extension contracts are live, tested seams

- Status: Accepted
- Decision date: 2026-12-05
- Supersedes: none
- Related: ADR-0006 (plugin signature and isolation), `Docs/EXPANSION-PLAYBOOK.md` section 7

## Context

The v6.0 code had plugin, step, deploy, content-gate and enterprise contracts, but several were not reachable from the live pipeline:

- `steps.paths` declared nine steps; the runner accepted only `[hashtable]$Context` in the first 12 lines, so the shipped `[string]$Root` steps were skipped and only one step ran, in the wrong phase.
- `plugins.enabled` was declared in config and schema but never read.
- `contentGate.gateTypes` was implemented but never called; `Invoke-ContentGate` passed strings to gates that expected `FileInfo`, so `.Extension` was null and no gate could fire.
- Language plugins satisfied the Flat contract but were never executed.
- Deploy targets were a closed `switch`; the playbook told authors to add a module that nothing loaded.
- `Start-GSync` was a monolith with no phase/context seam.
- Hooks had no explicit script/command extension key; `hooks.preCommit` was overloaded as both install list and script path.
- Enterprise adapters were a hard-coded import list.
- Multi-repo `repoOverrides` could not vary steps/plugins per repo.

## Decision

Make every extension seam a live, tested contract:

1. Steps accept per-step `phase`, both `Context` and `Root` contracts (AST-based), and `steps.failOnError`.
2. `plugins.enabled` is the master switch; `plugins.executeLanguagePlugins` opts into Flat live execution.
3. `contentGate.gateTypes` runs in pre-push; `Invoke-ContentGate` normalizes `FileInfo`.
4. Deploy targets support `Modules/DeployTargets.<Type>.psm1` discovery.
5. `Core/SyncPipeline.psm1` exposes `pre-sync`, `post-fetch`, `pre-commit`, `post-commit`, `pre-push`, `post-push` with a context object.
6. Hooks add `hooks.scripts.<phase>` and `hooks.commands.<phase>`.
7. Enterprise adapters are discovered; optional licensing/RBAC adapters load with `-IncludeOptional`.
8. Multi-repo `repoOverrides` accept `steps` and `plugins` via a temporary overlay.
9. Each seam has a contract test; `ConfigKeys.Tests.ps1` rejects dead extension keys.

## Consequences

- Existing configs keep working: new keys default to the old behaviour (`plugins.executeLanguagePlugins=false`, `contentGate.gateTypes=[]`, `steps.failOnError=false`).
- Extension authors no longer edit `gsync.module.psm1` for the covered seams.
- The pipeline remains PowerShell 5.1 compatible; the PS 5.1 runtime constraint is unchanged.
- API/queue/worker control plane remains deferred (roadmap 2b/2e).

## Evidence

- `Tests/Extensibility.Tests.ps1`: Steps Root/per-step, plugins.enabled, language opt-in, deploy registry.
- `Tests/ContentGate.Tests.ps1`: gateTypes live wiring.
- `Tests/SyncPipeline.Tests.ps1`: phase registration and isolation.
- `Tests/HookExtension.Tests.ps1`: scripts/commands.
- `Tests/EnterpriseDiscovery.Tests.ps1`: adapter discovery and repoOverrides schema.
- `Tests/ConfigKeys.Tests.ps1`: no dead extension key.