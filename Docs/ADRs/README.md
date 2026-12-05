# _Sync process decision records (ADR)

Every architectural decision in this repository lives here, not in code comments
and not in the README. An ADR is

- a fact on its own: status, date, context, decision, consequences;
- accepted or superseded, never edited-in-place; supersession names the new
  ADR and the date.

## Index

| ADR | Title | Decision date |
|---|---|---|
| [ADR-0001](ADR-0001-flat-batch-runner.md) | Flat Pester, not scope isolation, is the right runner for this tool | 2026-11-13 |
| [ADR-0002](ADR-0002-sbom-policy-gate.md) | Supply-chain is verified by the CI pipeline, not promised by the README | 2026-11-13 |
| [ADR-0003](ADR-0003-no-self-certification.md) | This tool does not certify itself CMMI L5; it runs the process and shows the work | 2026-11-13 |
| [ADR-0004](ADR-0004-fix-closes-on-verified-green.md) | A fix closes on verified green, not on a promise | 2026-11-16 |
| [ADR-0005](ADR-0005-enterprise-skeleton.md) | Enterprise contracts ship as an opt-in skeleton, not a default police state | 2026-11-19 |
| [ADR-0006](ADR-0006-plugin-signature-and-isolation.md) | Third-party plugins are signed and isolated | 2026-11-26 |
| [ADR-0007](ADR-0007-extension-contracts.md) | Extension contracts are live, tested seams | 2026-12-05 |

## How an ADR enters this index

1. The change is measured and green under the gates CI runs
   (`syntax` → `test` / `ps51-smoke` / `arm64` / `macos` / `container` / `sbom`).
2. The ADR is written here naming the evidence that forced the decision.
3. `README.md` in this directory is the index; every ADR appears exactly once.
