# CMMI Maturity Assessment — `_Sync`

Assessment date: 2026-11-13 (first pass; self-assessed, no third-party
appraisal performed). Re-measured 2026-11-16 and 2026-12-02 after
process-metric engine corrections and extensibility waves (C++/Csharp/Kotlin
plugins, 10 step scripts, 6 enterprise adapters, git hooks auto-install,
contentGate, SLO deploymentFrequency, defect-prevention metrics). Scope: the
`_Sync` codebase itself (flat Pester test suite, Modules/, Steps/,
Plugins/, localization catalogs, CI workflow, SBOM, this document).
Evidence is taken from the code and CI, not from README claims. Verdict is
binding on this repository alone — it does not grade `_Build` or `_Tests`.

## Verdict

**Level 4 (Quantitatively Managed), with several Level 5 mechanisms operating.**
Single project, self-assessed; the remaining gap to an L5 rating is
organizational, not technical.

| CMMI area | Level | Evidence |
|---|---|---|
| Process definition & standards | **L3** | `Docs/ADRs/` (0001–0004), `Docs/Process-Adoption.md` |
| Quantitative management | **L4** | `Tests/process-baseline.json` (adoptionFloor incl. coverage, full-parity floors), trend file uploaded by CI |
| Defect prevention | **L5-local** | pre-commit / pre-push / post-commit hooks wired (`Install-GSyncHooks`), flake ledger with falsifiable gate, `syntax` CI job |
| Causal analysis | **L4** | `Run-Tests.ps1` opens a CAR per failing test; `Tests/CarGate.Tests.ps1` fails Open >14 days; `Tests/CarEffectiveness.Tests.ps1` demands ≥ 2 verified consecutive green executions post-fix plus mttrMinutes evidence |
| Continuous improvement | **L4/L5** | trend file appended by every SelfTest; raise-only floors; `Invoke-SyncProcessRatchet` available in `Modules/ProcessMetrics.psm1` |
| Verification & validation | **L4** | 447 tests, all jobs green across Linux / Windows (PS 5.1) / macOS (Apple Silicon) / arm64 / container |
| Configuration management | **L4** | `gsync.config.json` + schema, pre-push branch-protection rule, git tags + release provenance |
| Portability | **L5** | macOS + Linux + Windows CI jobs, native arm64 native self-test job, container build gate |
| Supply chain | **L5-local** | SBOM policy gate (`sbom` job), CycloneDX 1.5 |
| Multilingual / i18n | **L5** | 8 locales at key parity, `localeKeyWiring` 350/350, `i18nProseCoverage` 284/284 (floors 1.0) |
| Code reuse / DRY | **L5** | platform-neutral paths, shared functions owned once, governed duplication |

## What is genuinely L5-shaped

1. **Ledgers and gates are treated as code.** The flake ledger
   (`Tests/flake-ledger.json` + `FlakeLedger.Tests.ps1`) and the corrective-
   action queue (`Tests/CarGate.Tests.ps1`) each have planted-violation
   fixtures — they demonstrably fail when they should.
2. **The floors are real and ratcheted.** This tool measures adoption classes
   at full parity: platformPathLiterals **119/119**, localeKeyWiring **350/350**,
   i18nProseCoverage **284/284**; all floors are at 1.0. A gate that passes by
   construction is no gate — and on 2026-11-16 these gates caught their own
   engine inflating its denominator (73 reported sites for 45 real ones) and
   hiding one hardcoded error message behind a literal-pair bug. The floors
   are measured, not aspirational.
3. **CI evidence on every push.** Parse gate, stray type-name artifact guard,
   PSScriptAnalyzer (error-only, repo's own settings), Pester batch
   fail-closed, PS 5.1 smoke, macOS self-test + suite, arm64 native self-test,
   container build, SBOM policy gate, coverage gate, trend artefact. And the
   gates catch real defects: run #50 went red on POSIX (Windows-style
   separators in a path check), the failure was diagnosed from a planted-style
   assertion, fixed at the cause in the production path, and the next run went
   green across all jobs.
4. **A fix is proven, not promised.** `Tests/CarEffectiveness.Tests.ps1`
   requires a `Resolved` CAR to carry ≥ 2 consecutive verified green
   executions of the affected scope after the fix sha, plus `mttrMinutes`
   that reconciles `closedAt - openedAt`; the effectiveness is recorded in
   `Tests/car-ledger.json`, not in a promise.

## What is missing for a full L5 rating

1. **No independent appraisal.** The verdict here was reached by the author,
   not by an authorized SCAMPI appraiser with sponsor + on-site interviews.
2. **No escape-rate / MTTR SLO.** There is no production deployment + incident feed in
   this repository; the only escape-adjacent artefact is `Tests/ci-run-history.json`
   (change-failure rate over 90 days of `_Sync CI`), summarised in
   `Docs/Escape-Rate-SLO.md` and explicitly not an escape-rate/SLO/MTTR claim. An
   SLO can only be set when such a feed exists — and an appraisal candidate package
   exists today: `Docs/Appraisal-Dossier.md`.
3. **No cross-project evidence.** `_Sync` adoption is single-project; the
   published process is applied in two tools in this workspace but
   `_Sync` does not run the same module bodies that `_Build` runs.
4. **CAR closure-effectiveness audit — partially closed.** Until 2026-11-16
   the CAR gate failed stale `Open` records (14-day budget) but never sampled
   whether the fix worked. `Tests/CarEffectiveness.Tests.ps1` + committed
   `Tests/car-ledger.json` now require every `Resolved` record to carry at
   least 2 verified consecutive green executions of the affected scope AFTER
   the fix sha, plus `mttrMinutes == closedAt - openedAt`. The first record
   (`car-2026-11-16-001`) documents the Ubuntu/macOS CI failure and its fix
   with CI run numbers. This proves closure-by-record; it does not yet prove
   an audited escape rate or SLO.
5. **The flake ledger is green by absence.** It has zero entries; the budget
   (4/30 days) exists and is falsifiable, but a clean ledger is not proof that
   no intermittent test exists today.

## Prioritised remediation

1. Route incidents/support tickets into this repository to enable real SLOs
   and an audited escape rate.
2. Import a second project into this process, re-measure there, compare
   trends; the point of L5 is orchestration, not individual gates.
3. Close effectiveness review on CARs — mechanism shipped (gate + ledger +
   two verified records). Still open: auditing closure across a
   population of CARs, which needs a larger sample than two records.

## Metric-integrity pass (2026-11-16)

Three defects were found and fixed in the measurement itself; the point
is that the gauge was calibrated before the reading:

1. `Get-ProcessCodeFile` added the tool-root entry scripts TWICE, so
   every emit in `gsync.ps1`, `gsync.module.psm1` and `Run-Tests.ps1`
   counted as two. The offender list reported 73 sites where only 45
   existed. Fixed; the list now has 45 real sites.
2. The guard pattern did not know the prompt/error verbs added earlier
   (`Write-GSyncError`, `Write-StepTitle`, `Confirm-YesNo`, `Read-Host`),
   so four `Get-Command` guard lines in four DIFFERENT files were
   charged as translatable prose. Fixed; the list now has 41 real sites.
3. The prose detector matched string literals with a single regex that
   stopped at the first quote of EITHER kind, so a double-quoted
   message beginning with an apostrophe (`"'$projectDir' contains other
   repositories..."`) was captured as an empty literal and scored
   non-prose — one shipped hardcoded English error message hid from the
   gate. Fixed by matching each quote style as a pair; the message was
   localized (`gsync.err.notProjectRoot`).

All 42 real offender sites were localized across **all 8 locales** with
new keys key parity 350/350. The committed
`i18nProseCoverage` floor was raised from 0.80 to **1.0** and the measured
value is now **284/284**. Full suite **447 passed** (65 test files,
including 17 fixture-driven tests for ModuleDependencies/SyncSafety/Cleanup and the
6-test CAR closure-effectiveness gate);
`gsync.ps1 -SelfTest` 6/13 classes at parity (process-metrics expanded to 13
classes: platformPathLiterals, localeKeyWiring, i18nProseCoverage,
configKeyConsumption, auditTrailIntegrity, secretScanCoverage,
contentGateCoverage, hookExecutionRate, deploySuccessRate). The coverage floor
was ratcheted 49 -> **55** only after a fresh probe measured **58.11%**
(6,027 commands, 37 files). The first push of the ratchet went red on
Ubuntu and macOS (`Test-GSyncProtectedPath` relied on `GetFileName` with
Windows separators); the production path was fixed (normalize separators
first) and the falsifiability gate did its job — the run went red loudly.

The stale-claim corrections did not stop at an edit: `Tests/DocsDrift.Tests.ps1`
is a permanent gate that fails when the live docs drift from
`Tests/process-baseline.json`. Its fingerprints are derived from the baseline
(so raising an honest ratchet forces the docs to move), and it carries a
planted-violation falsifiability fixture.

The same pass deleted the dead alerting event API (`Initialize-Alerting`,
`Send-Alert`, `Test-Alerting`, `Clear-Alerting`) — zero callers anywhere in
the live path, and its `Add-SyncEventListener` branch was wired to a
`$script:EventManager` that nothing ever assigned. The canonical outbound
notification path (`Send-SyncNotification` with `alerting.*` > `webhook.*`
precedence, status normalization, on* gates) is now unit-tested.

## Verdict after this pass

**UNCHANGED - L4 with several L5 mechanisms operating; no further L5 step is
achievable in-repo without independent data or authority.** This document is
not a SCAMPI result, is not certification, and must never be cited as one.

What the code in this repository proves, with artifacts (not adjectives):

* Metric engine falsifiable and self-correcting: two counter bugs were found
   and fixed by re-measuring, then floors were ratcheted — `i18nProseCoverage`
   0.80 → 1.0 (measured 350/350), coverage floor 49 → 55 (measured 58.11%).
* All 8 locales at parity with every key reachable; all hardcoded user-facing
   prose localized (42 real sites, two real counter bugs hiding 1 site).
* CI goes red loudly and is diagnosed from assertions: run #50 red on
   POSIX → production-path fix → run #51 9/9 jobs green.
* Fix closure is proven, not promised: `Tests/CarEffectiveness.Tests.ps1` +
   `Tests/car-ledger.json` (`car-2026-11-16-001`, ≥2 verified green runs
   post-fix; mttrMinutes reconciles closedAt − openedAt).
* Docs drift is gated against `Tests/process-baseline.json`, with a
   planted-violation falsifiability fixture (`Tests/DocsDrift.Tests.ps1`).
* Full suite 447 passed / 1 skipped; `gsync.ps1 -SelfTest` 6/13 classes at parity mean 0.5326;
   CI latest main CI all CI jobs green across Linux / PS 5.1 / macOS / arm64 / container.

What is deliberately NOT claimed, because more code cannot close these gaps
(ADR-0003):

* No SCAMPI appraisal (requires an authorized Lead Appraiser + sponsor +
   on-site interviews; self-certification is forbidden here).
* No escape-rate / MTTR SLO (production incident feed `Tests/incident-ledger.json`
   is still empty — no data, no honest target).
* No cross-project evidence (`_Sync` adoption is single-project; sibling tools
   are independent by design).
* No audited CAR-population effectiveness (mechanism exists, two records exist —
   population evidence needs time and failures).
* The flake ledger is green by absence (0 entries ≠ proof).

**Limit statement (2026-12-06).** The remaining work is organizational, not
technical: (a) independent appraisal, (b) a routed incident feed long enough
to baseline, (c) a second project measured the same way, (d) a CAR/flake
evidence population, (e) sponsor + appraiser authority. Claiming anything
further would be self-certification. The honest ceiling without those inputs
is **L4 with several L5 mechanisms, fully measured** — reached on this date.

## Trạng thái đóng (2026-12-06)

Bản đánh giá cuối, số liệu mới nhất và điều kiện nâng verdict được gộp tại
[`CLOSEOUT-2026-11-26.md`](CLOSEOUT-2026-11-26.md). Verdict không đổi:
**L4 + L5-local**; 447 passed / 1 skipped, 65 file test, toàn bộ CI job xanh (latest main CI), SCAMPI và
dữ liệu incident vẫn là khoảng cách tổ chức.

## CI recovery (2026-12-02, latest main CI)

The suite went red on 2026-12-02 (runs #108–#122) on a single test:
`Tests/LiveCommandWiring.Tests.ps1` charged `Get-SloDeploymentFrequency` /
`Get-SyncProcessMetrics` — mentioned only in the locale-key comment at the top of
`gsync.module.psm1` — as missing imports, because the validator regex scanned the
raw source including comments. `ProcessMetrics.psm1` is deliberately loaded
on-demand by `gsync.ps1` (not in `$script:GSyncModules`), so `Get-Command` could
not resolve the names. Fix: the validator now strips block and line comments
before matching (the same comment-aware approach used in `ProcessMetrics.psm1`).
Full suite **447 passed / 1 skipped**; CI latest main CI **all CI jobs green**. No production code
changed — this was a false positive in the gate, not a product defect.

## Evidence index

Practice-to-evidence mapping: [`Appraisal-Traceability.md`](Appraisal-Traceability.md). It is self-assembled, not a SCAMPI result.
