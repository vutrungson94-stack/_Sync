# Escape-rate / change-failure SLO memo — `_Sync`

Date: 2026-11-16
ADR-0003 applies: this repository does not self-certify L5.

## What this is, and what it is NOT

This memo records the only escape-adjacent signal this repository can
honestly produce today from its own CI pipeline, and states plainly what it
cannot produce.

**Produced here (committed, reproducible, gated):**
`Tests/ci-run-history.json` — 90 days of runs of the primary `_Sync CI`
workflow. Result and rate:

```
_Sync CI, last 90d (history snapshot regenerated 2026-11-19):
  runs in window: 64
  success 38, failure 23, cancelled 3
  change-failure rate (success+failure denominator): 37.70%
  (failure here means THIS CI pipeline went red; not user-visible defects)
```

**NOT produced here (not enough real production data):**

- the production deployment feed of `_Sync` (a tool sold/distributed to
  customers) is not linked to this repository; an "escape rate" is by
  definition a defect that reached production, and no deployment + incident
  feed exists here to count one.
- MTTR is defined by durations of actual incidents. The incident ledger is
  valid (`Tests/IncidentLedger.Tests.ps1`) but empty (`incidents: []`); zero
  production MTTR samples exist, so no MTTR estimate is made — only SCAMPI
  reviewers looking at real production incidents could set one.
- no SLO target (escape-rate < X%, MTTR < Y minutes) is set until that data
  exists. Setting one would be aspiration, not SLO.

## What an escape-rate measurement WOULD require

1. A production distribution flow (releases, plugins, customers) plus a way
   to know which build reached a production machine.
2. An incident feed with actual incidents, severity and resolution timestamps
   appended to `Tests/incident-ledger.json`.
3. A gate comparing that feed against an escape-rate target — exactly the
   pattern `Tests/IncidentLedger.Tests.ps1` already validates structurally,
   except with a nonzero target, which requires data.
4. Third-party review of definition + data, per CMMI practice.

## What the CI history signal DOES tell a reviewer

- that the pipeline fails loudly instead of hiding reds as skip/green: 21 of
  50 non-cancelled recent main-workflow runs were red, 3 cancelled.
- that red runs during this measurement period are pushes during remediation
  development, not production incidents the process missed.
- that the repository still carries zero production incident records; the
  incident ledger is a working shell, not a measured SLO.
- that CAR effectiveness for `_Sync` is gated with one verified record
  (`car-2026-11-16-001`), not a population sample.

## The honest label

Use this document's figures as "current CI change-failure rate", nothing
else. Do not quote an escape rate, an MTTR, an availability number, or an
SLO from this repository. Those numbers do not exist yet. ADR-0003 stands;
this memo is the evidence a SCAMPI appraisal would request, not a finding.
