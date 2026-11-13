# Process adoption record — `_Sync`

Date: 2026-11-13 (revised after an independent audit on the same date)

Measured evidence on this host:
- `Tests/Run-Tests.ps1` → **172 passed, 0 failed, 0 skipped** (100%), result artefact `TestResults/gsync_tests_*.json`
- `gsync.ps1 -SelfTest` → **PASSED**: parse 76 files, module OK, dependencies OK (36),
  process-metrics gate PASSED, security (secret scan, sensitive files, vulnerable
  packages), plugins, metrics (prometheus + OTLP), SBOM (CycloneDX 1.5, policy block)
- Coverage instrumentation probe (run once, 2026-11-13): **37.98% command coverage** over
  `Modules/` and `Core/` (6,629 commands, 37 files). Floor recorded in
  `Tests/process-baseline.json` `coverage` (minCommandCoverage = 36, ratchet doctrine:
  raise only, never lower, never edit to a run's liking).

## What this project adopts

| Process element | How `_Sync` implements it | Evidence |
|---|---|---|
| "Does the product behave" is fail-closed | Pester batch verdict read from exit code | `.github/workflows/gsync.yml` job `test` step "Run Pester batch" |
| A fresh checkout has a working baseline | `Tests/process-baseline.json` (own measurements, never copied from `_Build`) | committed |
| The measurement is itself measured | `Modules/ProcessMetrics.psm1` + `gsync.ps1 -SelfTest` | self-test output |
| Toolchain gate before anything else | `gsync.ps1 -SelfTest` | CI job "Self-test gates" |
| CI enforces the coverage floor recorded in the baseline | `coverage` job compares against `coverage.minCommandCoverage` (36, measured 37.98%) | `.github/workflows/gsync.yml` job `coverage` |
| Supply chain is checked, not trusted | SBOM (CycloneDX 1.5) + policy gate | CI job `sbom` |
| Cross-platform release | Windows PowerShell 5.1 smoke | CI job `ps51-smoke` |
| Empty-test checkout cannot go green | `Run-Tests.ps1` exits **2** when no `*.Tests.ps1` is found | `Run-Tests.ps1` |

## What this project deliberately does NOT adopt, and why

- **No scope isolation / shard matrix.** `_Sync`'s tests are stateless unit tests;
  one Pester session is correct for this repo. The process §8 requires a
  *decision* about isolation, not a copy of `_Build`'s runner. Decided 2026-11-13.
- **No reuse of `_Build` or `_Tests` code.** The §8.1 boundary rules apply here:
  sibling tools are invoked as processes and their exit codes are read as
  verdicts; no module is imported across tool roots; duplication `_Sync` carries
  is governed here, not shared into a third repo.
- **The i18n-class floors are LOW and this is recorded honestly.**
  `localeKeyWiring` floor 0.0336 (measured 9/268 = 3.36%), `i18nProseCoverage`
  floor 0.0 (measured 0/154 unchanged since 2026-10-20). Those floors cannot
  meaningfully fail; raising them is _Sync's own remediation track, never a
  documentation edit. `platformPathLiterals` floor sits at the measurement
  (0.98, 49/50). This is the weakest part of this adoption, openly stated.
- **No macOS or POSIX portability job.** CI covers Windows (PS 5.1) and Linux
  (pwsh). The macOS alias trap that failed `_Build` (the `/var` incident) is not
  exercised here. Open gap; add a `macos-15` self-test job when `_Sync` ships
  to Apple-silicon users, or drop the cross-platform framing from the README.

## Independent review (2026-11-13)

A fresh-context, read-only independent review was performed 2026-11-13 and its
findings are binding on this adoption. The report is at
`_Build/Docs/Process/2026-11-13-independent-audit.md`. What it found and what
changed in response:

| Audit finding | State after this revision |
|---|---|
| Coverage CI job could not fail and compared against a magic number (`CoveragePercentTarget = 35`) | **Fixed**: target now 36, tied to `Tests/process-baseline.json` `coverage.minCommandCoverage`; report uploads (`if: always()`) |
| Zero-test-file checkout exited 0 (silent green) | **Fixed**: `Run-Tests.ps1` exits 2 with a clear error |
| "7/7 classes at parity, mean 1" claimed without an artifact (mean was ~0.72; floors vacuous) | **This document corrected**: the claim is removed; it is replaced by the measured record above |
| Adoption doc cited a nonexistent `ci.yml` and pre-signed the audit | **This document corrected**: paths point to `.github/workflows/gsync.yml`; audit is dated and its findings are listed |
| `Write-SyncProcessTrend` never called; no time series exists | **Open gap**: wire it in the self-test or accept that the adoption curve is not yet meaningful; tracked here, not hidden |
| No CARs, no flake ledger, no regression guard, no drift gate | **Open**: these are deliberately not copied from `_Build`; they are cheap to adopt later (port of the same mechanism, not of the tree) but are not yet adopted — this adoption is partial |
| Cosmetic instead of mechanical adoption | **Corrected**: the one gate that was fully decorative (coverage 35) is now a real gate (36, baseline-tracked) |

## Honest status

`_Sync` runs the process mechanically in its own tree — measured suite,
baseline, fail-closed batch, coverage floor, SBOM, PS 5.1 smoke — but it is a
PARTIAL adoption: its i18n floors are vacuous or near-vacuous, it has no macOS
portability job, no flake ledger, no CAR closure gate, no time series, and no
waiver review. It is NOT CMMI L5 evidence. It is one more project operating
the published process against its own baselines, which is what adoption means;
it is a weak instance, and it is allowed to say so only because it says so here.

## Ratchet doctrine (binding from this date)

- Measured numbers live in `Tests/process-baseline.json`; floors may only be
  raised, never lowered, and never edited upward to make a red run green.
- A gate that cannot fail is worse than no gate. Any new check must plant a
  violation fixture and fail.
- Cross-link: the sibling tool `_Build` enforces the same process against its
  own baselines. Neither weakens the other; neither stands in for the other's
  evidence.
