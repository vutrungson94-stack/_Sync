# ADR-0005: Enterprise skeleton as a separate, opt-in module

## Status
Accepted (2026-11-19)

## Context
_Sync has reached L4 + L5-local quality and is being positioned for
enterprise customers. Enterprise concerns (auth, audit, RBAC, tenancy,
licensing, secrets, HTTP API) are large, require real infrastructure
(IdP, license server, database), and must not destabilise the sync live
path or its 362-test gate.

## Decision
Ship the enterprise capabilities as a **separate, opt-in skeleton** under
`Enterprise/` rather than inside `Modules/`:

- Contracts (interfaces) return safe defaults and never throw on the default
  path, so the tool works without enterprise infrastructure.
- Adapters (env secrets, file audit store, local license) are the only code
  that touches the outside world and are real, usable today.
- `enterprise.enabled` defaults to `false`; `gsync.ps1` loads
  `Enterprise/Enterprise.psm1` only when enabled.
- `Enterprise/` is NOT scanned by `Reachability.Tests.ps1` (which only reads
  `Modules/*.psm1`), so the skeleton cannot rot the live-path gate.
- A `-Strict` switch on every contract function throws
  `NotImplementedException`, so tests can assert "not yet wired" honestly.

## Consequences
- Enterprise work can proceed in parallel without risking the sync gate.
- Customers can adopt incrementally: env secrets + file audit today,
  IdP/license server/API later, same contracts.
- The skeleton is NOT a product by itself: no UI, no SSO, no billing.
  Those are separate ADRs.
