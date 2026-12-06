# Appraisal traceability — `_Sync` (2026-12-06)

Self-assembled evidence index for a future appraiser. **Not a SCAMPI result,
not a certificate, not an organizational claim.** Verdict remains
**Level 4 (Quantitatively Managed) with L5-local mechanisms** — see
`Docs/CMMI-L5-Assessment.md` and `Docs/CLOSEOUT-2026-11-26.md`.

Every number below comes from `Tests/process-baseline.json`, a committed
artifact, or a CI run. No hash of the final commit is written here: run
`git log` for that. CI runs referenced are historical evidence, not a promise
about future runs.

## Measured snapshot (current)

| Item | Value | Artifact |
|---|---|---|
| Pester suite | 447 passed / 0 failed / 1 skipped, 65 test files | `Tests/process-baseline.json` |
| SelfTest | self-test gates PASSED (parse, config, module, dependencies, process-metrics, security, plugins, metrics, sbom) | `gsync.ps1 -SelfTest` |
| Adoption floors | `platformPathLiterals 119/119`, `localeKeyWiring 350/350`, `i18nProseCoverage 284/284` | SelfTest output + `Tests/process-baseline.json` |
| Command coverage | measured 58.11%, floor 55 (raise-only) | `Tests/process-baseline.json` |
| CI | all CI jobs green, latest main CI | `.github/workflows/gsync.yml`, GitHub Actions |
| Runtimes | pwsh 447 passed / 1 skipped; Windows PowerShell 5.1 PS 5.1 smoke: 160 files parse, 0 failures | `ps51-suite` CI job |
| Ledgers | `Tests/qpm-ledger.json` (escaped defects with closure), `Tests/car-ledger.json` (2 verified CARs), `Tests/flake-ledger.json` (0 open) | `Tests/` |
| SBOM / provenance | CycloneDX 1.5, 3 real components, provenance generated at run time | `build-reports/gsync-sbom.json`, `Modules/SupplyChain.psm1` |

## Practice → evidence matrix (illustrative MG v2.0 mapping)

| Practice | Evidence in code/artifacts | Status |
|---|---|---|
| PAAN02 — Establish a process | `Docs/Process-Adoption.md`, `Docs/ADRs/`, `README.md`; every change goes through baseline → gate → sync | done (repo-local) |
| PAAN03 — Define process requirements | `gsync.config.json` + `gsync.config.schema.json` (30+ sections); `Tests/ConfigKeys.Tests.ps1` rejects undeclared/dead keys | done |
| PAAN05 — Develop the process plan | `.github/workflows/gsync.yml` (10 jobs, all blocking; artifact uploads only are soft) | done |
| QIA01 — Collect process data | `Modules/Metrics.psm1` (Prometheus + OTLP), `Modules/ProcessControl.psm1` (incident/SLO + p-chart), `Modules/CrossProject.psm1` (report-only) | done |
| QIA02 — Quality baselines | `Tests/process-baseline.json`, `Tests/ci-run-history.json`, trend JSONL | done |
| QIA03 — Establish baselines | `Modules/ProcessMetrics.psm1`, `Tests/ProcessMetrics.Tests.ps1`, mutation/falsifiability fixtures | done |
| QIA04 — Analyze performance | `Docs/CMMI-L5-Assessment.md`, `Docs/Appraisal-Dossier.md`, control-chart findings in `Modules/ProcessControl.psm1` | done |
| QIA05 — Establish control | `gsync.ps1 -SelfTest`, `Tests/CarGate.Tests.ps1`, `Tests/FlakeLedger.Tests.ps1`, `Tests/ObservabilityWiring.Tests.ps1` | done |
| QIA06 — Monitor in statistical control | CI change-failure signal exists; production escape-rate/MTTR has no real feed (`Tests/incident-ledger.json` empty, `slo.enforce=false`) | **partial** |
| CAR03 — Causal analysis | `Tests/CarGate.Tests.ps1`, `Tests/CarEffectiveness.Tests.ps1`, `Tests/car-ledger.json` (2 records) | done (single repo) |
| SPS — Supply-chain baseline | `Modules/SupplyChain.psm1`, `Modules/PluginSecurity.psm1` (RSA plugin signature, fail-closed), SBOM policy job | done (repo-local) |
| IMP — Improvement | measured ratchets (coverage 55, adoption floors 1.0), `Modules/ProcessControl.psm1`, `Docs/ADRs/` | done (repo-local) |
| IMP L5 — Cross-project evidence | `Modules/CrossProject.psm1` measures other repos report-only; no second owner has ratified a baseline | **missing** |

## Security controls relevant to sync

- `Modules/Security.psm1`: secret scan, sensitive-file block, dependency audit.
- `Core/SyncContext.psm1`: AES-256 + HMAC-SHA256 state envelope with key id; wrong key fails closed.
- `Modules/PluginSecurity.psm1` + `Modules/PluginRegistry.psm1`: signed plugins, external plugins isolated in a child job, API version and tool-version window (`MinToolVersion`/`MaxToolVersion`) enforced.
- `Modules/EnterpriseBridge.psm1`: opt-in RBAC `sync:run` and audit outcome; disabled by default.
- AI commit is intentionally prioritised in the live path (operator decision); commit messages may be generated.

## What an appraiser still needs (not producible by more code)

1. Authorized Lead Appraiser + sponsor + interviews (SCAMPI).
2. A production incident feed with real timestamps/severity/recovery, then SLO with `enforce=true`.
3. A second project with its own ratified baseline and trend, proving the process transfers.
4. A larger CAR population for effectiveness sampling.

Until those exist, no document in this repository may claim L5 or certification.
