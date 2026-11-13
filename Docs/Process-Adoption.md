# Process adoption record — `_Sync`

Date: 2026-11-13 (rewritten after the Phase 1–5 pass; supersedes the 2026-11-13 audit-era version)

Measured evidence on this host (and confirmed by CI):
- `Tests/Run-Tests.ps1` → **177 passed, 0 failed, 0 skipped** (172 + 5 falsifiability tests), artefact `TestResults/gsync_tests_*.json`
- `gsync.ps1 -SelfTest` → **PASSED**: parse 76 files, config, module, dependencies 36,
  process-metrics 7/7 at parity mean 1.0, security (secret scan / sensitive files / vulnerable
  packages), plugins, metrics (prometheus + OTLP), SBOM (CycloneDX 1.5, policy block),
  trend sample appended to `Tests/TestResults/process-trend.jsonl`
- Coverage probe (2026-11-13): **37.98% command coverage** (6,629 commands, 37 files).
  CI gate enforces committed floor `coverage.minCommandCoverage = 36`
  (`Tests/process-baseline.json`). Baseline floors for adoption classes were
  ratcheted to full parity on the same day after a fresh engine re-scan:
  platformPathLiterals 74/74, localeKeyWiring 242/242, i18nProseCoverage 290/290.
- Independent review 2026-11-13 (fresh context, read-only):
  `_Build/Docs/Process/2026-11-13-independent-audit.md`. Its findings were
  remediated and its verdict is binding here: `_Sync` adoption is PARTIAL and
  this document says so rather than re-labelling it.

## What this project adopts

| Process element | How `_Sync` implements it | Evidence |
|---|---|---|
| Gates fail closed; verdict read from exit code | Pester batch reads exit code; Task YAML will not `exit 0` silently | `gsync.yml` job `test` step "Run Pester batch" |
| A fresh checkout has a working baseline | `Tests/process-baseline.json` (own measurements) | committed |
| The measurement is itself measured | `Modules/ProcessMetrics.psm1` + `gsync.ps1 -SelfTest` checks 7/7 classes at parity | self-test output |
| Floors at full parity for all 7 classes | 2026-11-13 re-scan: 74/74, 242/242, 290/290; floors raised to 1.0 (never lowered) | `Tests/process-baseline.json` `adoptionFloor` |
| Toolchain gate before any work | `gsync.ps1 -SelfTest` | CI job `syntax` is the entry gate for every other job; `test`, `ps51-smoke`, `sbom`, `otel`, `arm64`, `container`, `macos` all `needs: syntax` |
| CI verifies the container builds and entry point runs | Container job, native amd64 gate | `gsync.yml` job `container` |
| CI verifies arm64 natively | arm64 job, self-test gates | `gsync.yml` job `arm64` |
| CI verifies macOS (Apple Silicon) | macOS job: self-test + full Pester batch (~1m); passed on CI | `gsync.yml` job `macos` |
| Coverage CI job fails below the committed floor | `coverage.minCommandCoverage = 36` vs measured 37.98%; report artifact uploaded always | `gsync.yml` job `coverage` |
| A fresh checkout cannot go green with zero tests | `Run-Tests.ps1` exits **2** when no `*.Tests.ps1` found (was silent `exit 0` — found by the audit) | `Run-Tests.ps1` |
| The trend curve is recorded per run | `gsync.ps1 -SelfTest` appends to `Tests/TestResults/process-trend.jsonl` (ci/local channel); CI uploads `gsync-process-trend` | `gsync.ps1`, workflow step |
| Process ratchet doctrine | Apply raise-only verdicts from engine; floors never lowered to adjuvate a run | this doc + `process-baseline.json` |
| Flake escapes are tracked | `Tests/flake-ledger.json` + `Tests/FlakeLedger.Tests.ps1` (falsifiability fixtures); committed zero entries; 4/30-day budget | committed |
| Verifying failing tests open corrective-action records automatically | `Run-Tests.ps1` writes a CAR per failing test on failure; CI uploads `TestResults/car/` | `Run-Tests.ps1`, workflow step |
| No CAR accumulates stale open records | `Tests/CarGate.Tests.ps1` fails on Open >14 days, falsifiability fixture required | committed |
| Architectural decisions recorded in ADRs | `Docs/ADRs/` (0001-0003) + index | committed |
| Maturity verdict recorded honestly | `Docs/CMMI-L5-Assessment.md` (L4 with L5 mechanisms; not CMMI L5) | committed |
| Stray type-name artifacts cannot ship | CI guard on workspace root (hashtable-as-path coercion) | `gsync.yml` job `syntax` step "Guard against stray type-name artifacts" |
| Every shipped PowerShell file parses in CI | CI parse gate over 75 files | `gsync.yml` job `syntax` step "Parse every shipped script" |
| Hygiene gates exist here, too | `Modules/` scanned; `Run-Tests.ps1` flat; `PSScriptAnalyzerSettings.psd1` honoured | `PSScriptAnalyzerSettings.psd1`, CI analyzer step |
| Supply chain is checked, not trusted | SBOM (CycloneDX 1.5) + policy gate | CI job `sbom` |
| Cross-platform release | Linux (pwsh), Windows (PS 5.1), macOS (Apple Silicon) jobs | `gsync.yml` jobs |

## What this project deliberately does NOT adopt, and why

- **No scope isolation / shard matrix.** `_Sync`'s tests are stateless unit tests;
  one Pester session is correct for this repo. The decision is recorded here.
- **No reuse of `_Build` or `_Tests` code.** Tools in this workspace stay
  independent; `_Sync` invokes siblings as external processes and reads exit
  codes (ADR-0007 in `_Build`). This project wrote its own flake-ledger
  mechanism (same process pattern, own implementation).
- **i18n floors were RAISED FROM 0/0.0336 to 1.0** on 2026-11-13 after re-measuring
  the engine on the current tree: the code had been migrated but the floors were
  stale 2026-10-20 snapshots. No code migration was needed; no coverage figure
  was moved without measure.
- **Costs/artifact retention 30 days** etc. — no CI dependencies beyond this.

## Independent review (2026-11-13)

Remediation from that review (the adoption audit), same day:

| Audit finding | State after Phase 1–5 |
|---|---|
| Coverage job could not fail; magic 35 untracked | **Fixed**: floor 36 committed, gate live, report always uploaded |
| Zero-test-file checkout exit 0 | **Fixed**: exit 2 |
| "7/7 classes parity, mean 1" claim unverifiable | **Measured**: mean 1.0 (242/242, 290/290, 74/74) confirmed by engine re-scan; the claim is now backed by an artifact |
| Adoption doc cited nonexistent `ci.yml` | **Fixed** in this revision |
| `Write-SyncProcessTrend` never called | **Wired**: `gsync.ps1 -SelfTest` appends a sample (ci/local channel); CI uploads `gsync-process-trend` |
| No trend artifact | **Added**: `gsync.yml` job `test` step "Upload process-trend sample" |
| No macOS job | **Added**: `macos` job, Apple Silicon runner; full suite passes (verified in CI run 43420810419) |
| No flake ledger | **Added**: `Tests/flake-ledger.json` (zero entries) + falsifiable gate, 4/30 days budget |
| i18n floors vacuous | **Fixed**: remeasured at parity 1.0, floors raised accordingly |
| Container multi-arch built flaky under QEMU | **Fixed**: native amd64 gate (docker build & entrypoint are what matters; arm64 covered natively by the arm64 job) |
| SBOM/coverage | unchanged (were already gated) |
| Orphan adoption | **This project runs the full gate set independently**, not as a proxy for `_Build` |

## Honest status

`_Sync` runs the process mechanically in its own tree: committed measured
baselines, fail-closed batches, real coverage gate, full parity adoption floors,
trend hooked, macOS + arm64 + PS 5.1 + Linux + container jobs green, flake
ledger with fixtures, auto-evidence artifact uploads. It is NOT CMMI L5
evidence: single project, self-assessed, no third-party audit authority, no
CAR closure mechanism, no cross-project threading of its measurements.
That is exactly what it says on the tin.

## Ratchet doctrine (binding from this date)

- Measured numbers live in `Tests/process-baseline.json`; floors may only be
  raised, never lowered, and never edited upward to make a red run green.
- A gate that cannot fail is worse than no gate: any new check must plant a
  violation fixture and fail.
- Cross-link: the sibling tool `_Build` enforces the same process against its
  own baselines. Neither weakens the other; neither stands in for the other's
  evidence.
