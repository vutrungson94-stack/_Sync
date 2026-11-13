# ADR-0002 - Supply-chain is verified by the CI pipeline, not promised by the README

Status: Accepted
Date: 2026-11-13

## Context

This tool holds the keys to every repository it touches. A supply-chain story
that exists only as documentation is worthless: nobody checks it when a
dependency arrives.

## Decision

The `sbom` CI job regenerates the CycloneDX 1.5 SBOM on every push, writes it
under `build-reports/`, and fails on any component denied by the policy gate.
The report is uploaded as an artefact (event `pull_request` excepted). The
coverage gate is the same doctrine: `coverage.minCommandCoverage` is a number
measured and recorded in `Tests/process-baseline.json`, and the job fails
below it.

## Consequences

- The CI job is readable proof on every commit; no claims needed.
- A transitive vulnerable dependency fails the pipeline the same way a failing
  test does — visible, blocking, and reviewable.
- The SBOM artifact plus the coverage report artefact together describe what
  shipped and how much of it was exercised.
