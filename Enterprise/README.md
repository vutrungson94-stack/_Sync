# Enterprise skeleton

This directory is the **contract layer** for selling _Sync into enterprises. It
is intentionally **not** part of the sync live path (`Modules/`, `gsync.ps1`),
so it can evolve without touching the 317-test suite or the CI gate.

## Layout

```
Enterprise/
├── Enterprise.psm1          # index module: imports every contract
├── Contracts/                # interfaces (stubs returning safe defaults)
│   ├── AuthContract.psm1     # Get-CurrentUser, Test-Permission, SSO
│   ├── AuditLogContract.psm1 # Write-AuditEntry, Get-AuditTrail, Test-AuditIntegrity
│   ├── SecretsContract.psm1  # Get-Secret / Set-Secret (provider pattern)
│   ├── LicensingContract.psm1 # Get-License, Test-FeatureEnabled
│   ├── RbacContract.psm1     # roles + permission matrix
│   ├── TenancyContract.psm1  # multi-tenant context
│   └── ApiContract.psm1      # route registration + OpenAPI
├── Adapters/                 # real, usable-today implementations
│   ├── EnvSecretsProvider.psm1
│   ├── FileAuditStore.psm1
│   └── LocalLicenseProvider.psm1
├── config/enterprise.config.schema.json
├── api/openapi.yaml
└── README.md
```

## Status

| Capability | Status | Notes |
|---|---|---|
| Auth (anonymous default) | Skeleton | Set `$env:GSYNC_USER_ID` etc. to impersonate; real IdP is TODO |
| Audit log (JSONL + sha256 chain) | **Real** | `Append-AuditEntry` / `Test-AuditChain` work today |
| Secrets (env provider) | **Real** | Vault/KeyVault/AWS SM throw `NotImplementedException` |
| Licensing (local file) | **Real** | `GSYNC_LICENSE_FILE` or community default |
| RBAC (4 built-in roles) | Skeleton | Custom roles via `Add-Role` |
| Tenancy (single default tenant) | Skeleton | `New-Tenant` works in-process |
| HTTP API | Skeleton | Routes registered in memory; no listener yet |

## How to apply later

1. Flip `enterprise.enabled = true` in `gsync.config.json`.
2. `gsync.ps1` loads `Enterprise/Enterprise.psm1` when enabled (guarded block).
3. Replace each `# SKELETON` function with a real implementation; the
   contract signatures and tests do not change, so callers never break.
4. Add a real IdP / license server / HTTP listener behind the same functions.

## Rules

- Contracts **never** throw on the default path — they return safe defaults so
  the tool keeps working without enterprise infrastructure.
- Adapters are the only place that touches the outside world (env, files,
  network). Contracts stay pure.
- Every contract function has a `-Strict` switch that throws
  `NotImplementedException`; tests use it to assert "not yet wired".
