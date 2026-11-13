# ADR-0003 - This tool does not certify itself CMMI L5; it runs the process and shows the work

Status: Accepted
Date: 2026-11-13

## Context

The 2026-11-13 independent audit confirmed what a self-assessment cannot do by
itself: no amount of green gates makes an organization CMMI Level 5 Optimizing.
The realistic state of this repository is: an independently running instance of
a published verification process, self-assessed and self-measured, with the
gaps disclosed in `Docs/Process-Adoption.md`.

## Decision

- This project never markets itself as "CMMI L5" or "L5-certified"; marketing
  claims carry this decision.
- This project records its measurements honestly in `Tests/process-baseline.json`
  (raise-only floors) and its review outcomes in `Docs/Process-Adoption.md`.
- Sibling tools `_Build` and `_Tests` stay independent systems. They borrow
  this project (external process, exit code read as verdict); they do not
  import its modules; this project does not import theirs.

## Consequences

- An outside appraiser is the only source of CMMI-level claims, for this repo
  and for its siblings.
- Internal gates enforce the process per cohort-class (floors, flake budget,
  CAR queue) — none of which is theatre: every gate carries a fixture that
  proves it fails when it should.
- The gap list in `Docs/Process-Adoption.md` is the binding inventory of
  outstanding remediation; every item on it is real and dated.
