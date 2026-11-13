# ADR-0001 - Flat Pester, not scope isolation, is the right runner for this tool

Status: Accepted
Date: 2026-11-13

## Context

The sibling tool `_Build` runs its test suite as ~125 scopes, each state-sensitive
scope in its own child process, because module-global state leaks between scopes.
That shape is correct for a tool that load-stores a large module graph.

`_Sync` is a different kind of tool: a small, self-contained synchronizer whose
tests exercise git/fs/process boundaries rather than a shared in-process graph.

## Decision

`Run-Tests.ps1` runs every `*.Tests.ps1` in one Pester session, fails closed
(exit code 2 when no tests are found — silently green was a finding of the
2026-11-13 independent audit), and CI's `test` job reads that exit code.

## Consequences

- No shard matrix, no scope map, no per-scope baseline — deliberately.
- Any future state-mutating test suite must re-open this decision before being
  added to the batch, not after it already flakes.
- The flake ledger (`Tests/flake-ledger.json`) and the CAR gate
  (`Tests/CarGate.Tests.ps1`) watch the flat batch from the outside.
