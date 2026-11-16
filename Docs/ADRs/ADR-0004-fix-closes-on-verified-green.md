# ADR-0004 — A fix closes on verified green, not on a promise

Decision date: 2026-11-16
Status: accepted

## Context

The corrective-action queue existed in two layers:

* `Tests/CarGate.Tests.ps1` fails records left Open longer than 14 days —
  review debt. It never asked the harder question: **did the fix hold?**
* `Run-Tests.ps1` opens a CAR for every failing test, but nothing in the
  repo ever recorded the verification that closes one, so a "we fixed it"
  claim could ship untested by the process itself.

Run #50 of the CI pipeline (2026-11-16) was the first real defect recorded
here: `Test-GSyncProtectedPath` trusted `[System.IO.Path]::GetFileName`
with Windows separators, which on POSIX is one filename, so the
protected-name check never matched and the suite went red on Ubuntu and
macOS while Windows stayed green. It was closed at the cause (separators
are normalized before the leaf is taken) as `car-2026-11-16-001`.

## Decision

A `Resolved` corrective-action record must carry closure evidence in a
committed, append-oriented ledger (`Tests/car-ledger.json`), checked by
`Tests/CarEffectiveness.Tests.ps1`:

* at least 2 consecutive executions of the affected scope that stayed
  green **after** the fix commit, referenced by `verifiedRunIds`
  (`local:*` and CI run IDs);
* `verifiedConsecutiveGreen >= 2`;
* `mttrMinutes` must equal `closedAt - openedAt` to the minute;
* `fixCommit` must be a real sha, `severity` must be `SEV1-SEV4`, and
  open records still expire after 14 days.

Fixtures plant violations of each rule and assert the validator reports
them; the gate is falsifiable by construction.
The first effectiveness record documents the run-#50 incident with its CI
run numbers.

## Consequences

* Every future CAR closure requires the evidence-gathering step it used to
  skip: fix, then re-verify the scope at least twice (locally + CI), then
  commit the ledger entry.
* This narrows the effectiveness gap for individual records; it does NOT
  prove an escape-rate SLO or an org-wide audit, and no SLO is set here
  (no production incident data exists yet; setting one would be a wish, not
  an SLO).
* If the ledger keeps lying (runs that were never green, invented shas),
  the gate catches it the next time anyone reads `mttrMinutes` against
  `closedAt - openedAt`.
