# Appraisal dossier — `_Sync`

Assessment date: 2026-12-06 (self-assessed; NOT a SCAMPI appraisal)
Verdict: **Level 4 (Quantitatively Managed), with Level 5-local mechanisms.**
This document maps this repository to the practices an appraiser would ask
about. It is NOT a SCAMPI appraisal, not a certificate, and cannot be cited
as one by any party. ADR-0003 binds.

**Scope**: `_Sync` only — a standalone portable git-sync harness. Sibling
tools `_Build` and `_Tests` are independent repositories; this dossier does
not grade them, and no evidence below comes from them.

## What the reviewer can verify with one command

```powershell
./gsync.ps1 -SelfTest    # expect: PASSED, exit 0
```

## Actual numbers (measured 2026-12-05, not copied)

| Capability | Measured |
|---|---|
| Pester suite | 447 passed, 0 failed, 1 skipped (65 test files) |
| SelfTest | self-test gates, parse 162 files, 6/13 process-metric classes at parity, mean 0.5326 |
| Quality/coverage floors | floors 1.0 (adoption), floor 55 (coverage); coverage measured 58.11%, ratcheted up only after measured |
| CI main-workflow, 90d | 41 success / 26 failure / 5 cancelled; change-failure rate 38.81% (72 runs, regenerated 2026-11-19) |

## Practice mapping (MG v2.0, illustrative)

| Practice | Evidence | Status |
|---|---|---|
| PAAN02 — Establishing a process | `AGENTS.md`, `README.md`, `gtest`-style gate set in `gsync.ps1 -SelfTest` | done |
| PAAN03 — Defining process requirements | `gsync.config.json` + schema; `Tests/Documentation.Tests.ps1` | done |
| PAAN05 — Developing the process plan | `.github/workflows/gsync.yml` (sharded jobs, all green); `Docs/Process-Adoption.md` | done |
| QIA01 — Collecting process data | `Tests/ProcessMetrics.psm1` trend + `Tests/TestResults/process-trend.jsonl` | done |
| QIA02 — Process performance baseline | `Tests/process-baseline.json`, `Tests/ci-run-history.json` | done |
| QIA03 — Establishing process performance baselines | `Tests/ProcessMetrics.Tests.ps1`, floors at parity | done |
| QIA04 — Analyzing process performance | `Docs/CMMI-L5-Assessment.md`, `Docs/Process-Adoption.md`, `Docs/Escape-Rate-SLO.md` | done |
| QIA05 — Establishing process control | `-SelfTest` gate suite; `Compare-TestProcessTrend`; [SELFTEST] exit codes; CAR-staleness gate | done |
| QIA06 — Monitoring the process in statistical control | No SLO gate and no `slo` section exist in this repository (verified: no SLO gate in `gsync.ps1 -SelfTest`, none in `Tests/process-baseline.json`). The CI change-failure signal now exists as `Tests/ci-run-history.json` + the recompute gate (`Tests/CiRunHistory.Tests.ps1`); production behaviour is unmeasured. | partial |
| CAR03 — Corrective action reports | `Tests/CarGate.Tests.ps1`; `Tests/CarEffectiveness.Tests.ps1`; two verified records in `Tests/car-ledger.json` (`car-2026-11-16-001`, `car-2026-11-17-001`) | done (2 records) |
| SPS — Establishing a supply chain baseline | `Modules/SupplyChain.psm1`, `sbom` CI job | done |
| IMP — Assessing process improvement | `Docs/CMMI-L5-Assessment.md`, `Docs/ADRs/ADR-0004-fix-closes-on-verified-green.md` | done |
| IMP Level 5 — Cross-project evidence | None; each sibling repo is self-assessed only. No project has adopted this repo's process under _Sync's authority; cross-project evidence doesn't exist without an externally accepted adoption. | **missing — stated honestly** |

## Known limitations (the honest gap list)

1. Production escape-rate / MTTR SLO: **none set** — there is no production deployment + incident feed in this repository; any target would be aspiration.
2. Cross-project adoption evidence: **none recorded** — a second project would need to run the same ratchet and have its numbers logged under its own baseline with its owner's approval, not just `_Sync`'s word.
3. CAR closure-effectiveness: **two records** (`car-2026-11-16-001`, `car-2026-11-17-001`), still not a population sample.
4. SCAMPI appraisal: **none performed** — no lead appraiser, no sponsor, no interviews.
5. CI failure data exists (`Tests/ci-run-history.json`) but is **not an escape-rate SLO** and is not labeled as one.

## Cập nhật lần cuối (2026-12-06)

Số liệu đóng: 447 passed / 0 failed / 1 skipped (65 file test), toàn bộ CI job xanh
(latest main CI), 447 passed / 1 skipped trên pwsh và PS 5.1 smoke: 160 files parse, 0 failures trên PS 5.1. Xem
[`CLOSEOUT-2026-11-26.md`](CLOSEOUT-2026-11-26.md) cho phạm vi, rủi ro đã xử lý
và các hướng mở rộng tương lai được ghi chú nhưng cố ý chưa làm.

## Evidence index

Practice-to-evidence mapping: [`Appraisal-Traceability.md`](Appraisal-Traceability.md). It is self-assembled, not a SCAMPI result.
