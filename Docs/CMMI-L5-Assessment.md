# CMMI Maturity Assessment — `_Sync`

Assessment date: 2026-11-13 (first pass; self-assessed, no third-party
appraisal performed)
Scope: the `_Sync` codebase itself (flat Pester test suite, Modules/, Steps/,
Plugins/, localization catalogs, CI workflow, SBOM, this document).
Evidence is taken from the code and CI, not from README claims. Verdict is
binding on this repository alone — it does not grade `_Build` or `_Tests`.

## Verdict

**Level 4 (Quantitatively Managed), with several Level 5 mechanisms operating.**
Single project, self-assessed; the remaining gap to an L5 rating is
organizational, not technical.

| CMMI area | Level | Evidence |
|---|---|---|
| Process definition & standards | **L3** | `Docs/ADRs/` (0001–0003), `Docs/Process-Adoption.md` |
| Quantitative management | **L4** | `Tests/process-baseline.json` (adoptionFloor incl. coverage, full-parity floors), trend file uploaded by CI |
| Defect prevention | **L5-local** | pre-commit / pre-push hooks wired (`Install-GSyncHooks`), flake ledger with falsifiable gate, `syntax` CI job |
| Causal analysis | **L4** | `Run-Tests.ps1` opens a CAR per failing test (fix fired first in the flat batch, before its artifact exists in CI); `Tests/CarGate.Tests.ps1` fails on records open >14 days |
| Continuous improvement | **L4/L5** | trend file appended by every SelfTest; raise-only floors; `Find-RatchetCandidates` is available in `Modules/ProcessMetrics.psm1` |
| Verification & validation | **L4** | 179 tests, all jobs green across Linux / Windows (PS 5.1) / macOS (Apple Silicon) / arm64 / container |
| Configuration management | **L4** | `gsync.config.json` + schema, pre-push branch-protection rule, git tags + release provenance |
| Portability | **L5** | macOS + Linux + Windows CI jobs, native arm64 native self-test job, container build gate |
| Supply chain | **L5-local** | SBOM policy gate (`sbom` job), CycloneDX 1.5 |
| Multilingual / i18n | **L5** | 7 locales at key parity, `localeKeyWiring` 242/242, `i18nProseCoverage` 290/290 (floors 1.0, re-measured engine) |
| Code reuse / DRY | **L5** | platform-neutral paths, shared functions owned once, governed duplication |

## What is genuinely L5-shaped

1. **Ledgers and gates are treated as code.** The flake ledger
   (`Tests/flake-ledger.json` + `FlakeLedger.Tests.ps1`) and the corrective-
   action queue (`Tests/CarGate.Tests.ps1`) each have planted-violation
   fixtures — they demonstrably fail when they should.
2. **The floors are real and ratcheted.** On 2026-11-13 all seven adoption
   classes were re-measured at full parity (74/74, 242/242, 290/290), and the
   committed floors were raised to 1.0. A gate that passes by construction is
   no gate; these now bite.
3. **CI evidence on every push.** Parse gate, stray type-name artifact guard,
   PSScriptAnalyzer (error-only, repo's own settings), Pester batch
   fail-closed, PS 5.1 smoke, macOS self-test + suite, arm64 native self-test,
   container build, SBOM policy gate, over-(or-above)-budget coverage gate,
   trend artefact.

## What is missing for a full L5 rating

1. **No independent appraisal.** The verdict here was reached by the author,
   not by an authorized SCAMPI appraiser with sponsor + on-site interviews.
2. **No escape-rate / MTTR SLO.** There is no objective with targets derived
   from accessibility/availability or correctness objectives, because there is
   no incident feed into this repository to measure against. Adding one is
   honest only once incident data exists.
3. **No cross-project evidence.** `_Sync` adoption is single-project; the
   published process is applied in two tools in this workspace but
   `_Sync` does not run the same module bodies that `_Build` runs.
4. **No CAR closure-effectiveness audit.** The gate fails stale `Open` records
   (14-day budget); it does not currently sample whether the fix worked.
5. **The flake ledger is green by absence.** It has zero entries; the budget
   (4/30 days) exists and is falsifiable, but a clean ledger is not proof that
   no intermittent test exists today.

## Prioritised remediation

1. Route incidents/support tickets into this repository to enable real SLOs
   and an audited escape rate.
2. Import a second project into this process, re-measure there, compare
   trends; the point of L5 is orchestration, not individual gates.
3. Close effectiveness review on CARs (a gate that sampled "after fix, scope X
   is green N times consecutively").

## Verdict after this pass

**UNCHANGED - L4 with several L5 mechanisms operating.** This document is not
a SCAMPI result, is not certification, and must never be cited as one.
