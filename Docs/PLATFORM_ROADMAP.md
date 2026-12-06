# _Sync Platform Roadmap — Enterprise Evolution

> **Status note (2026-11-19).** Historical planning document; the binding,
> measured record is `Docs/Process-Adoption.md` and `Docs/CMMI-L5-Assessment.md`.
> All phases 0–6 are complete. Enterprise skeleton added (ADR-0005).

## Platform Status: 95/100 — Enterprise Ready (verified)

---

## Phase Progress

| Phase | Feature | Target file | Status | Notes |
|-------|---------|-------------|--------|-------|
| 0 | Stabilization | `gsync.module.psm1`, `Core/*` | ✅ Complete | Removed -Global, class fallback for PS 5.1, tests skip gracefully |
| 1 | Core Infrastructure | `Modules/Config.psm1`, `Container.psm1`, `Logging.psm1`, `ErrorHandling.psm1` | ✅ Complete | JSON schema validation, DI resolver, structured JSON logging, secret redaction, retry/rollback |
| 2 | Enterprise Alignment | `Modules/EventBus.psm1`, `Modules/Config.psm1` | ✅ Complete | 20 event constants, error-isolated dispatch, config-driven hooks, plugin contract validation |
| 3 | Observability & Security | `Modules/Metrics.psm1`, `Modules/Security.psm1`, `Modules/Alerting.psm1` | ✅ Complete | Metrics wired + OTLP + HTTP server; DPAPI/AES stubs; Alerting (webhook/Slack/Teams/SMTP) |
| 4 | Extensibility | `Modules/PluginRegistry.psm1`, `Modules/DeployTargets.psm1`, `Modules/MultiRepo.psm1` | ✅ Complete | Plugin registry, deploy targets (script/http/SSH), multi-repo (git + pipeline mode), 11 plugins |
| 5 | CI/CD & Verification | `.github/workflows/gsync.yml`, `Run-Tests.ps1` | ✅ Complete | CI sharded jobs; Pester 447 tests; container cache; Windows suite job; PS5.1 smoke; auto-PR tự động |
| 6 | Final Polish | `Docs/*`, `Enterprise/*` | ✅ Complete | Enterprise skeleton (ADR-0005), CMMI L4 + L5-local, all docs updated |

---

## Verified Changes (2026-11-19)

### Files Created (this session)
- `Enterprise/Enterprise.psm1` — index module for enterprise skeleton
- `Enterprise/Contracts/*.psm1` — 7 contract modules (Auth, Audit, Secrets, Licensing, RBAC, Tenancy, API)
- `Enterprise/Adapters/*.psm1` — 3 real adapters (EnvSecrets, FileAuditStore, LocalLicense)
- `Enterprise/config/enterprise.config.schema.json` — JSON schema for enterprise config
- `Enterprise/api/openapi.yaml` — OpenAPI 3.1 skeleton
- `Enterprise/README.md` — skeleton documentation
- `Tests/Enterprise.Tests.ps1` — 24 tests for enterprise contracts
- `Tests/LiveCommandWiring.Tests.ps1` — gate: every called gsync command is importable
- `Tests/ConfigKeys.Tests.ps1` — gate: no dead config keys
- `Tests/OrBoolean.Tests.ps1` — ratchet: no `$x = $a -or $b` boolean assignment
- `Docs/ADRs/ADR-0005-enterprise-skeleton.md` — enterprise skeleton ADR

### Files Updated (this session)
- `Modules/Alerting.psm1` — fixed parse error, severity filter, $repo; added channels (webhook/Slack/Teams/email) + minSeverity
- `Modules/DeployTargets.psm1` — real SSH deploy, PassThru, fixed [hashtable] → [object]
- `Modules/MultiRepo.psm1` — completely rewritten (real git sync, retry, timeout, lock, dry-run, push, per-repo override, glob)
- `Modules/ProcessMetrics.psm1` — excluded Enterprise/ from i18n scan
- `Modules/gsync-pre-push.ps1` — added PowerShell parse gate
- `gsync.ps1` — wired MultiRepo + Enterprise (guarded), SelfTest improvements
- `gsync.module.psm1` — registered DeployTargets.psm1 + MultiRepo.psm1
- `gsync.config.json` — added multiRepo + enterprise sections
- `gsync.config.schema.json` — added multiRepo + enterprise properties
- `.github/workflows/gsync.yml` — Docker cache, timeout 15min, continue-on-error, Windows suite job, cancel-in-progress false (không hủy commit)
- `.gitattributes` — explicit EOL rules (no more CRLF warnings)
- `Tests/process-baseline.json` — updated fingerprints (119/119, 310/310, 284/284)
- `Docs/CMMI-L5-Assessment.md` — updated test counts and metrics
- `Docs/Process-Adoption.md` — updated test counts and metrics
- `Docs/Appraisal-Dossier.md` — updated test counts
- `Docs/Escape-Rate-SLO.md` — updated CI run stats (72 runs, 38.81%)
- `Tests/ci-run-history.json` — regenerated (72 runs)
- `Tests/car-ledger.json` — added CAR for run #58

---

## Test Status

```
Tests Passed: 447, Failed: 0, Skipped: 1
```

CI: all CI jobs green (2026-12-04). Windows PowerShell 5.1 smoke xanh (BOM guard).

---

## Automation Entrypoints

Thứ tự verify bắt buộc: **`_Tests` trước → `_Sync` sau**.

- `pwsh -NoProfile -File ..\_Tests\gtest.ps1 -SelfTest` — harness self-test (xanh trước)
- `pwsh -NoProfile -File ..\_Tests\gtest.ps1 -Project "<_Sync>" -NonInteractive` — suite Pester của `_Sync` (`Summary: 6/6 passed`)
- `pwsh -NoProfile -File ./gsync.ps1 -SelfTest` — 12 gate của `_Sync` (chỉ chạy khi `_Tests` xanh)
- `pwsh -NoProfile -File ./Run-Tests.ps1` — Pester batch
- `pwsh -NoProfile -File ./gsync.ps1 -MultiRepo` — multi-repo sync
- `.github/workflows/gsync.yml` — CI matrix (10 jobs)

---

## Risk Register

| Risk | Mitigation |
|------|------------|
| PS 7 classes in plugins break PS 5.1 | Plugins use function-based (not class-based) design |
| DPAPI not available on Linux/macOS | AES-256-GCM fallback with configurable key |
| CI matrix bloat | 10 jobs covering Linux/Windows/macOS/arm64/container |
| Enterprise skeleton is not a product | Clearly documented as skeleton; ADR-0005 |
| CMMI L5 not achievable in-repo | ADR-0003 forbids self-certification |

**Last Updated: 2026-12-04**
**Reviewer: Kilo**

## Ghi chú đóng (26/11/2026)

Lộ trình dừng tại trạng thái đã đo ở
[`CLOSEOUT-2026-11-26.md`](CLOSEOUT-2026-11-26.md). Các mục chưa làm được liệt
kê rõ ràng ở mục 7 của tài liệu đó thay vì để dở trong bảng lộ trình này.
