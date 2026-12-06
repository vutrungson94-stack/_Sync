# _Sync — Expansion Playbook

## Mục tiêu

Open-code project `_Sync` theo đúng chuẩn CMMI L5-local + khả năng mở rộng (extensibility). Mỗi đợt mở rộng (expansion cycle) tuân thủ quy trình bắt buộc 5 bước:

1. Tạo feature branch
2. Implement code theo pattern hiện có (không tự tạo phong cách mới)
3. Chạy `gsync.ps1 -SelfTest` để verify các self-test gate pass
4. Commit kèm commit message giải thích "why" (theo Definition of Done)
5. Push và verify CI all CI jobs green

## 1. Quy trình mỗi đợt mở rộng (mẫu)

### Bước 1 — Tạo feature branch

```powershell
# Tạo branch từ main (không được push trực tiếp main theo branch-protection)
git checkout main
git pull origin main
git checkout -b feature/<TEN-VDL>-<SO-HIEU>
git push -u origin feature/<TEN-VDL>-<SO-HIEU>
```

### Bước 2 — Implement code theo pattern hiện có

- **Plugin**: thêm file `.psm1` dưới `Plugins/` theo chuẩn `LanguagePlugin.Base.ps1` (flat) hoặc `Get-XxxPluginInfo` (prefixed), xuất ra `GetPluginInfo`.
- **Step**: thêm file `.ps1` dưới `Steps/` theo chuẩn `sync-healthcheck.ps1` (param `$Root`, `$ConfigPath`, best-effort, `exit 0`).
- **Deploy target**: thêm `DeployTargets.Xxx.psm1` theo chuẩn `DeployTargets.psm1`, đăng ký vào `gsync.config.json` `deploy.targets`.
- **Enterprise adapter**: thêm adapter dưới `Enterprise/Adapters/` theo contract tương ứng trong `Enterprise/Contracts/`.
- **Metric class**: thêm `New-ProcessAdoptionClass` mới trong `Modules/ProcessMetrics.psm1` (không được self-certifying `buildSuccessRate = 100`).

### Bước 3 — Verify theo thứ tự bắt buộc: `_Tests` trước, `_Sync` sau

Sau khi sửa xong, **không** chạy `_Sync` ngay. Thứ tự bắt buộc (theo `_Tests/AGENTS.md` §2):

```powershell
# 3a. Dùng _Tests (harness gtest) kiểm tra project đích PASS trước
pwsh -NoProfile -NonInteractive -ExecutionPolicy Bypass -File ..\_Tests\gtest.ps1 -SelfTest
pwsh -NoProfile -NonInteractive -ExecutionPolicy Bypass -File ..\_Tests\gtest.ps1 -Project "<duong-dan-toi-_Sync>" -NonInteractive

# 3b. Chỉ khi _Tests xanh mới chạy _Sync SelfTest
.\gsync.ps1 -SelfTest
```

- `_Tests` phải xanh trước: `gtest -SelfTest` exit 0, và `-Project` in `Summary: 6/6 passed` / exit 0.
- Sau đó `_Sync -SelfTest` phải xanh: parse, config, module, dependencies 55, process-metrics, security, plugins 14, metrics, SBOM, cross-project.
- Nếu `_Tests` đỏ → sửa tiếp, **không** được chạy `_Sync` để "cho qua".

### Bước 4 — Commit kèm "why" (Definition of Done)

Commit message chuẩn:

```
<type>(<scope>): <what>

- Why: <ly-do-do-thay-doi> [tham chiếu CAR-/ADR-/PR # nếu có]
- Files changed:
  - path1
  - ...
```

Ví dụ:
```
feat(plugin): add smtp deploy target

- Why: Gửi báo cáo sync qua email cho team vận hành khi sync thành công/thất bại
- Traceability: CAR-2026-12-03-001
- Files changed:
  - Modules/DeployTargets.Smtp.psm1
```

Không được:
- Commit subject là snippet code (ví dụ `chore: update const chromeFlags = [` → sai)
- Commit có subject nhưng không có body "why"
- Commit trực tiếp lên `main` (bị branch-protection chặn)

### Bước 5 — Push và verify CI

```powershell
git push origin feature/<TEN-VDL>-<SO-HIEU>
```

Sau đó vào GitHub Actions verify toàn bộ 10 jobs (Linux, Windows PS 5.1, macOS arm64, container, coverage, Windows suite) đều xanh trước khi merge PR.

---

## 2. Ưu tiên mở rộng (theo thứ tự đề xuất)

Dưới đây là các đợt expansion sắp xếp theo thứ tự thực hiện. Sau mỗi đợt, gợi ý đợt mở rộng kế tiếp.

### Đợt 1: Deploy Targets (mức độ L5-local) — CAO NHẤT

**Mục đích:** Thêm kiểu deploy target mới để báo cáo sync qua các kênh ngoài.

**Hiện tại:** `deploy.targets` hỗ trợ `notify`, `http`, `ssh` (3 loại).

**Thêm bằng code:**
1. `Modules/DeployTargets.Smtp.psm1` — gửi email qua SMTP (bắt lệnh `Invoke-SmtpNotification`).
2. `Modules/DeployTargets.Slack.psm1` — Slack webhook (bắt lệnh `Invoke-SlackNotification`).
3. Cập nhật `gsync.config.json` → `deploy.targets` list thêm mục mới.
4. Nếu cần contract mới: `Enterprise/Contracts/DeployContract.psm1`.

**Verify:** `_Tests` xanh (`gtest -SelfTest` + `-Project`) → `gsync.ps1 -SelfTest` self-test xanh → commit "why" → push → toàn bộ CI job xanh.

**Đợt mở rộng kế tiếp (sau Đợt 1):** Thêm `DeployTargets.Teams.psm1` và `DeployTargets.Discord.psm1`.

---

### Đợt 2: Sync Steps (mức độ L5)

**Mục đích:** Thêm bước sync mới cho security scan và dependency audit.

**Hiện tại:** `steps.paths` có 5 bước: healthcheck, remote-check, validate-baseline, audit, precommit-check.

**Thêm bằng code:**
1. `Steps/sync-security-scan.ps1` — scan mã nguồn, secret, pattern theo chuẩn `sync-healthcheck.ps1`.
2. `Steps/sync-dependency-audit.ps1` — kiểm tra phụ thuộc / SBOM (lấy từ SBOM policy gate).
3. Thêm vào `gsync.config.json` → `steps.paths` (hoặc config flag `steps.enabled` cho từng bước).

**Verify:** `_Tests` xanh (`gtest -SelfTest` + `-Project`) → `gsync.ps1 -SelfTest` self-test xanh → commit "why" → push → toàn bộ CI job xanh.

**Đợt mở rộng kế tiếp (sau Đợt 2):** Thêm `sync-performance-check.ps1`.

---

### Đợt 3: Enterprise RBAC (mức độ L5-local)

**Mục đích:** Hoàn thiện RBAC adapter — hiện tại `rbac.enabled = false`, chỉ có skeleton.

**Hiện tại:** `Enterprise/Adapters/` có `RbacProvider.psm1` nhưng chưa triển khai logic đầy đủ. `Enterprise/Contracts/RbacContract.psm1` có sẵn.

**Thêm bằng code:**
1. Triển khai `RbacProvider.psm1`: validate role assignments, check permissions trước các hành động quan trọng (push, deploy target).
2. `Modules/EnterpriseBridge.psm1`: wire RBAC vào sync path.
3. `gsync.config.json` → `enterprise.rbac.enabled = true` (opt-in).

**Verify:** `_Tests` xanh (`gtest -SelfTest` + `-Project`) → `gsync.ps1 -SelfTest` self-test xanh → commit "why" → push → toàn bộ CI job xanh.

**Đợt mở rộng kế tiếp (sau Đợt 3):** Implement `LicensingProvider.psm1` logic đầy đủ (hiện tại có file nhưng chưa đầy đủ logic licensing check).

---

### Đợt 4: Content Gate Types (mức độ L5)

**Mục đích:** Thêm loại content gate mới ngoài `licenseHeader`.

**Hiện tại:** `contentGate.gateTypes` chỉ có `licenseHeader`.

**Thêm bằng code:**
1. Mở rộng `gsync.config.json` → `contentGate.gateTypes` thêm `schemaOrg`, `priceValidation`.
2. `Modules/ContentGate.psm1`: implement validator cho từng type mới.
3. `Locales/*`: thêm locale key cho các gate type mới (giữ key parity 1.0).

**Verify:** `_Tests` xanh (`gtest -SelfTest` + `-Project`) → `gsync.ps1 -SelfTest` self-test xanh → commit "why" → push → toàn bộ CI job xanh.

**Đợt mở rộng kế tiếp (sau Đợt 4):** Thêm gate type `securityHeaders` (Kiểm tra headers bảo mật HTTP).

---

### Đợt 5: Metrics Classes (mức độ cẩn trọng — tránh self-certifying)

**Mục đích:** Thêm class metrics mới nhưng chỉ khi có dữ liệu đo lường thực tế.

**Hiện tại:** 9 class: `platformPathLiterals`, `localeKeyWiring`, `i18nProseCoverage`, `configKeyConsumption`, `auditTrailIntegrity`, `secretScanCoverage`, `contentGateCoverage`, `hookExecutionRate`, `deploySuccessRate`.

**CẨN THẲNG:** Theo ADR-0003, không được tạo self-certifying metric (`buildSuccessRate = 100`). Chỉ thêm metric khi có data thực.

**Thêm bằng code (ví dụ an toàn):**
1. Thêm class `ciFailureRate90d` (từ CI run history `Tests/ci-run-history.json`) — đo thực tế, không hardcode.
2. Thêm vào `Modules/ProcessMetrics.psm1` qua `New-ProcessAdoptionClass`.
3. Ratchet floor chỉ sau khi probe đo được giá trị thực (tương tự coverge floor 49 → 55 sau khi đo 58.11%).

**Verify:** `_Tests` xanh (`gtest -SelfTest` + `-Project`) → `gsync.ps1 -SelfTest` self-test xanh → commit "why" → push → toàn bộ CI job xanh.

**Đợt mở rộng kế tiếp (sau Đợt 5):** Thêm `testPassRate` (từ Pester results) khi có cơ sở đo lường thực.

---

### Đợt 6: Locales (mức độ L5 — đã đạt) — ĐÓNG, KHÔNG MỞ RỘNG THÊM

> **Ghi chú đóng (2026-12-04):** Locale đã đạt key parity 1.0 cho 8 ngôn ngữ
> (`de, en, es, fr, ja, ko, vi, zh`) và `i18nProseCoverage` 284/284. **Không cần
> thêm locale mới và không cần mở rộng key nữa.** Đợt này đóng; mọi yêu cầu mở
> rộng sau này không bao gồm locale.

**Mục đích:** Thêm locale mới hoặc mở rộng keys (đã đạt key parity 1.0 cho 8 locale).

**Hiện tại:** 8 locale (`de, en, es, fr, ja, ko, vi, zh`), key parity 1.0 (350/350), `i18nProseCoverage` 284/284.

**Thêm bằng code (tùy chọn):**
1. Copy `en.json` làm base, dịch hết 350 keys thành locale mới (ví dụ `ar.json`).
2. Cập nhật `gsync.module.psm1` locale wiring nếu cần.

**Verify:** `_Tests` xanh (`gtest -SelfTest` + `-Project`) → `gsync.ps1 -SelfTest` self-test xanh → commit "why" → push → toàn bộ CI job xanh.

---

## 3. Định nghĩa hoàn thành (Definition of Done) cho mỗi đợt

- [ ] Feature branch đã tạo từ `main`
- [ ] Code tuân theo pattern hiện có
- [ ] **`_Tests` xanh trước**: `gtest.ps1 -SelfTest` exit 0 + `gtest.ps1 -Project "<_Sync>"` in `Summary: 6/6 passed`
- [ ] **`_Sync` xanh sau**: `gsync.ps1 -SelfTest` self-test gates
- [ ] Commit message có subject `type(scope): what` + body `- Why: ...` (có traceability ref nếu có)
- [ ] Không commit trực tiếp lên `main` (branch-protection)
- [ ] Push lên remote, toàn bộ CI job xanh, sau đó mới merge PR

---

## 4. Ví dụ commit message chuẩn (thay cho "chore: update const chromeFlags = [")

**Sai (không đạt chuẩn):**
```
chore: update const chromeFlags = [
```

**Đúng (đã có why + traceability):**
```
feat(config): add smtp deploy target

- Why: Gửi báo cáo sync qua email cho team vận hành khi sync thành công/thất bại
- Traceability: CAR-2026-12-03-001
- Files changed:
  - Modules/DeployTargets.Smtp.psm1
```

---

## 5. Lưu ý khi mở rộng

- **Không tự cấp phần mềm CMMI L5**: theo ADR-0003, project không được marketing bản thân là "CMMI L5" hoặc "L5-certified"; appraisal chỉ được bởi Lead Appraiser có sponsorship.
- **Không self-certifying metric**: không bao giờ set `buildSuccessRate = 100` hoặc metric cố định; chỉ dùng giá trị đo lường thực.
- **Tách concern**: `_Build`, `_Tests`, `_Sync` staying independent (ADR-0007) — không import module lẫn nhau.

---

## 6. Nâng trần quy mô (scale) — đã làm & hoãn (2026-12-04)

### 6.1. Đã triển khai (mở rộng nội bộ, không đổi kiến trúc)

| Mã | Việc | File | Ghi chú |
|---|---|---|---|
| 2a | Thay `Start-Job` mỗi repo bằng **runspace pool** (`MaxParallel` worker) | `Modules/MultiRepo.psm1` | Nâng trần từ ~vài chục repo lên hàng trăm repo; worker self-contained giữ nguyên. Kèm sửa phân giải `pwsh` exe (dotnet host) cho đúng trong pool. |
| 2c | **Rotation** cho `SyncEvents.log` (`logging.maxLogFiles/maxLogSizeMB`) | `Modules/Logging.psm1` (`Invoke-GSyncLogFileRotation`), `Core/SyncEventManager.psm1` | Trước đây 2 key này không có consumer. `LogPath` không đổi nên test cũ vẫn xanh. |
| 2d | **Sharding** state multi-repo theo repo (`.gsync-multirepo.state.d/<hash>.json`) | `Modules/MultiRepo.psm1` | Worker đọc shard của chính nó (O(1) theo số repo); vẫn ghi file gộp để tương thích ngược. |
| 3b | **Cache** kết quả validate schema theo hash (config + size/mtime schema) | `Modules/Config.psm1` (`Test-GSyncConfig`) | Per-process; tiến trình mới luôn đọc nguội. |

### 6.2. Sửa kèm (test/product robustness, lộ ra khi chạy qua `_Tests`)

| Việc | File | Ghi chú |
|---|---|---|
| `Invoke-GSyncFailureRecovery` đọc `$script:GSyncConfig` chưa set (StrictMode throw) | `gsync.module.psm1` | Khởi tạo `$script:GSyncConfig = $null` top-level. |
| ConfigKeys gate không nhận quoted dotted-path `'eventBus.enabled'` | `Tests/ConfigKeys.Tests.ps1` | Thêm nhận `'name.` / `"name.` + nested `[name.` / `name]` / `name)`; hết false-positive `eventBus`. |
| RbacProvider test dùng storePath tương đối theo CWD | `Tests/EnterpriseRbac.Tests.ps1` | storePath tuyệt đối theo `$PSScriptRoot` (CWD-independent khi chạy qua gtest). |
| `RestoreSnapshot` chạy `git reset --hard` trên CWD lạ (mất thay đổi chưa commit) | `Core/SyncRollback.psm1` | Chỉ chạy git ops khi CWD khớp `snapshot.WorkingDir`. |
| Deploy type enum thiếu `teams`/`discord` | `gsync.config.schema.json` + `Tests/ConfigSchemaSync.Tests.ps1` | Thêm enum + gate falsifiability. |
| PS 5.1 parse fail do non-ASCII không BOM | `gsync.module.psm1` + `Tools/Check-Bom.ps1` | Thêm BOM + guard CI. |

### 6.3. Nâng cấp nhỏ (đã làm 2026-12-04)

| Việc | File | Ghi chú |
|---|---|---|
| `Export-SyncMetricsFile` (JSONL bền vững) | `Modules/Metrics.psm1` | Thay in-memory; gộp được nhiều worker. |
| BOM cho 36 file test/config non-ASCII | `Tools/Check-Bom.ps1 -Fix` | Entry/module bắt buộc; test/config giờ cũng có. |
| Auto-PR resilient + checkout v7 | `.github/workflows/auto-pr-merge.yml` | `gh` có sẵn + `|| true`; hết warning Node.js. |
| `can_approve_pull_request_reviews=true` + `cancel-in-progress=false` | repo setting + `gsync.yml` | CI tự động hoàn toàn, không hủy commit. |

### 6.4. Hoãn — cố ý chưa làm (ghi chú để sau này đụng tới)

| Mã | Hướng | Lý do hoãn | Điều kiện để làm |
|---|---|---|---|
| 2b | **Hàng đợi việc + worker pull** (đa worker/đa máy) | Là **sản phẩm mới** (queue, lock phân tán) | Khi có nhu cầu sync đồng thời nhiều máy; thay lock cục bộ bằng lock phân tán. |
| 2e | **Control plane HTTP** (`Start-ApiServer` là stub) | Cần listener + auth + TLS + persist job | Chỉ khi 2b được yêu cầu. |
| 3a | **Bỏ ràng buộc PS 5.1** | Ràng buộc **vận hành**, không phải kỹ thuật | Xác nhận không còn consumer chạy PS 5.1. |

### 6.5. Cảnh báo vận hành

- `Restore-SyncSnapshot` đã được vá (chỉ chạy git ops khi CWD khớp `snapshot.WorkingDir`), nhưng **vẫn nên commit trước khi chạy full suite** để an toàn.
- gtest report writer có thể crash (0x1B) khi output chứa ANSI; không ảnh hưởng verdict test.
- Push nhiều commit liên tiếp: mỗi commit có run CI riêng (cancel-in-progress=false), chạy tuần tự — không mất commit nhưng CI lâu hơn; batch commit để nhanh.

## 7. Extension seams v6.1 — đã hiện thực (2026-12-06)

Mục này thay thế các mô tả cũ ở mục 4 khi có xung đột. Tất cả seam dưới đây đều có test trong `Tests/Extensibility.Tests.ps1`, `Tests/SyncPipeline.Tests.ps1`, `Tests/HookExtension.Tests.ps1`, `Tests/EnterpriseDiscovery.Tests.ps1`, `Tests/ContentGate.Tests.ps1`, `Tests/ConfigKeys.Tests.ps1`.

### 7.1. Hai hợp đồng plugin

| Contract | Hàm bắt buộc | Hàm chạy live |
|---|---|---|
| Prefixed | `<Name>-GetPluginInfo`, `<Name>-InvokePluginValidate`, `<Name>-InvokePluginSync` | `InvokePluginSync` |
| Flat | `Get-PluginInfo`, `Invoke-PluginBuild`, `Invoke-PluginTest`, `Invoke-PluginLint` | `Invoke-PluginPreflight/Build/Test/Lint` **chỉ khi** `plugins.executeLanguagePlugins=true` |

- `plugins.enabled=false` là công tắc tổng: không load, không chạy plugin.
- `plugins.executeLanguagePlugins` mặc định `false` (validation-only). Đặt `true` để chạy build/test/lint/preflight trong live pipeline.
- `Resolve-PluginCommand` so khớp đã chuẩn hóa dấu gạch nối, nên `Invoke-PluginBuild` (Flat) và `GitPlugin-InvokePluginSync` (Prefixed) đều phân giải đúng.
- Plugin ngoài `Plugins/` (`plugins.pluginPaths`) luôn chạy trong child job; signature fail-closed theo ADR-0006.

### 7.2. Steps — per-step phase + hai contract

`steps.paths` nhận entry dạng string hoặc object:

```json
"steps": {
  "enabled": true,
  "failOnError": false,
  "paths": [
    { "path": "Steps/sync-healthcheck.ps1", "phase": "pre-sync" },
    { "path": "Steps/sync-precommit-check.ps1", "phase": "pre-commit" },
    { "path": "Steps/sync-audit.ps1", "phase": "post-sync", "failOnError": true }
  ],
  "phase": "post-sync"
}
```

- Phase hợp lệ: `pre-sync`, `pre-commit`, `post-sync`, `post-commit`, `pre-push`, `post-push`.
- Contract nhận cả `param([hashtable]$Context)` và `param([string]$Root, [string]$ConfigPath)`; runner dùng AST để biết tham số, không còn regex 12 dòng.
- `steps.failOnError=true` biến step lỗi thành sync đỏ; mặc định `false` (best-effort).
- Step không có contract bị bỏ qua có chủ đích; test `Steps Root contract and per-step phase` giữ hành vi này.

### 7.3. Deploy target registry

- Built-in: `script`, `http`, `ssh`, `smtp`, `slack`, `teams`, `discord`, `notify`.
- External: đặt `Modules/DeployTargets.<Type>.psm1`, export `Invoke-DeployTarget -Target $Target -Config $Config` trả về `@{ ExitCode; Output }`.
- `Import-DeployTargetTypes` tự quét; `Get-DeployTargetTypes` liệt kê; `Register-DeployTargetType` đăng ký tay.
- Không còn phải sửa `switch` trong `DeployTargets.psm1` để thêm type.

### 7.4. ContentGate

- `contentGate.gateTypes` đã nối vào pre-push. Để `[]` là tắt; liệt kê type để bật.
- `Invoke-ContentGate` chuẩn hóa file path thành `FileInfo` trước khi gọi từng gate (trước đây các gate nhận string nên `.Extension` null và không bao giờ chạy).
- `contentGate.runProjectGates`/`projectGates` giữ nguyên.

### 7.5. Pipeline phase/context

`Core/SyncPipeline.psm1`:

```powershell
Register-SyncPipelineHandler -Phase pre-commit -Name 'my-hook' -Handler {
    param($Context)
    # $Context: Phase, Project, Config, ConfigPath, DryRun, CorrelationId, TenantId, LocalBranch, RemoteName, Upstream, CommitsAhead, CommitsBehind
}
```

Các phase được gọi tại: `pre-sync`, `post-fetch`, `pre-commit`, `post-commit`, `pre-push`, `post-push`. Handler lỗi được ghi nhận, không làm sập sync.

### 7.6. Hooks

- `hooks.preCommit/prePush/postCommit/postPush`: danh sách **hook type** để cài (giữ tương thích).
- `hooks.scripts.<phase>`: danh sách đường dẫn `.ps1` dot-source.
- `hooks.commands.<phase>`: danh sách lệnh chạy trong child PowerShell.
- `Invoke-GSyncHook` chạy cả ba nguồn; script/command lỗi làm hook đỏ.

### 7.7. Enterprise adapter discovery

- `Get-EnterpriseAdapters` liệt kê mọi `Enterprise/Adapters/*.psm1`.
- `Import-EnterpriseAdapters` load 6 adapter mặc định; `-IncludeOptional` load thêm `LicensingProvider`/`RbacProvider`.
- `GSYNC_ENTERPRISE_ADAPTER_PATH` (phân tách `;`) load adapter ngoài.
- `Start-ApiServer` vẫn là stub; API/queue/worker là roadmap 2b/2e.

### 7.8. Multi-repo per-repo override

`multiRepo.repoOverrides.<repo|basename>` nhận thêm `steps` và `plugins`. Ở `mode=pipeline`, worker tạo overlay tạm từ override và set `GSYNC_CONFIG_OVERLAY` cho lần chạy gsync của repo đó.

### 7.9. Test seam

| Seam | Test |
|---|---|
| Steps Root/per-step/failOnError | `Extensibility.Tests.ps1` |
| plugins.enabled/executeLanguagePlugins | `Extensibility.Tests.ps1` |
| Deploy registry | `Extensibility.Tests.ps1` |
| ContentGate gateTypes | `ContentGate.Tests.ps1` |
| Pipeline phases | `SyncPipeline.Tests.ps1` |
| Hook scripts/commands | `HookExtension.Tests.ps1` |
| Enterprise discovery/repoOverrides | `EnterpriseDiscovery.Tests.ps1` |
| Extension key không chết | `ConfigKeys.Tests.ps1` |

### 7.10. Phiên bản và deprecation

- `Get-GSyncPluginApiVersion` trả về `1.0` (nguồn: `PluginRegistry.psm1`).
- Plugin khai báo `ApiVersion`; `Invoke-SyncPluginGate` từ chối `ApiVersion` khác `1.0`.
- Khi cần breaking change: tăng `ApiVersion`, giữ cờ tương thích trong một chu kỳ, ghi ADR mới, cập nhật playbook và test gate.
- Ràng buộc PowerShell 5.1 vẫn giữ (ADR/roadmap 3a); mọi seam mới phải parse được trên 5.1.

### 7.11. P3 — mở rộng tiếp (2026-12-06)

- **Phase động**: `Register-SyncPipelineHandler -Phase <bất-kỳ>` và `steps.paths[].phase` không còn `ValidateSet`; `Get-SyncPipelinePhases` / `Get-SyncStepPhases` liệt kê phase.
- **ContentGate registry**: đặt `Modules/ContentGates.<Type>.psm1` export `Invoke-ContentGateType`; khai báo `contentGate.gatePaths`; `Get-ContentGateTypes`.
- **Deploy target external root**: `deploy.targetPaths` bổ sung thư mục ngoài `Modules/`; `Import-DeployTargetTypes -AdditionalRoot`.
- **MultiRepo override tổng quát**: `repoOverrides.<repo>` truyền nguyên object qua overlay (không chỉ `steps/plugins`).
- **Plugin isolation timeout**: `plugins.isolationTimeoutSec` (mặc định 120).
- **Core module auto-discovery**: quét `Core/*.psm1` bổ sung vào danh sách import.
- Test: `Extensibility.Tests.ps1` (custom phase, content-gate registry, deploy.targetPaths), `MultiRepo.Tests.ps1` (overlay tổng quát).

### 7.12. P4 — tool root + enterprise adapter path (2026-12-06)

- `Get-GSyncToolRoot` trả về thư mục chứa `gsync.ps1`; MultiRepo dùng để tự loại trừ tool root.
- `enterprise.adapterPath` (mảng) load thêm adapter ngoài; `Import-EnterpriseAdapters -AdditionalPath`.
- Test: `EnterpriseDiscovery.Tests.ps1` (external adapter, tool root).

### 7.13. P5 — multi-repo 2-repo override test (2026-12-06)

- `MultiRepo.Tests.ps1`: hai repo trong `mode=pipeline`, mỗi repo có `repoOverrides` khác nhau (`steps`, `deploy`, `plugins`, `contentGate`), xác nhận overlay riêng từng repo.
- Thay đổi nhỏ: MultiRepo truyền overlay qua `-ConfigOverlay` thay vì env var chung.
- Bổ sung contract test cho seam đã có.

### 7.14. P6 — config-driven API routes (2026-12-06)

- `enterprise.api.routes`: mảng `{ method, path, handler }`; `Import-ApiRoutesFromConfig`.
- `Invoke-ApiRoute -Method -Path` dispatch route; `Start-ApiServer -Config` import routes.
- Test: `EnterpriseDiscovery.Tests.ps1` (config routes, malformed entries).

### 7.18. P10 — API bearer auth (2026-12-06)

- `enterprise.api.requireAuth` (mặc định `true`), `tokenEnv` (mặc định `GSYNC_API_TOKEN`).
- `Test-ApiAuthorized` so sánh constant-time; thiếu token -> 401.
- `Invoke-ApiRoute -RequireAuth`; response `Cache-Control: no-store`.
- Token chỉ đọc từ env, không log.
- Test: `EnterpriseDiscovery.Tests.ps1` (auth 401/200).

### 7.19. P11 — API body/rate limits (2026-12-06)

- `enterprise.api.maxBodyBytes` (mặc định 1 MiB), `rateLimitPerMinute` (60).
- `Invoke-ApiRoute` trả 413 khi body quá lớn, 429 khi vượt rate.
- `Start-ApiServer` kiểm tra `Content-Length` trước khi đọc body.
- Rate bucket in-memory, tự dọn bucket cũ.
- Test: `EnterpriseDiscovery.Tests.ps1` (413/429).

### 7.20. CI note — comma/semicolon test lists (2026-12-06)

- `Run-Tests.ps1 -IncludeTests/-ExcludeTests` nhận list phân tách bằng `,` hoặc `;`.
- Workflow có thể truyền một token `A.ps1,B.ps1`; runner tự tách.
- Tránh tái phạm lỗi `noTestFiles` khi include nhiều file.

### 7.15. P7 — real HttpListener (2026-12-06)

- `Start-ApiServer -Start` chạy `System.Net.HttpListener`; `Stop-ApiServer` dừng.
- Route handler nhận `Body`; `Invoke-ApiRoute` dispatch.
- Test listener thật skip trên Windows (HttpListener block khi stop); Linux CI chạy.

### 7.16. P8 — file-backed queue (2026-12-06)

- `Enterprise/Adapters/QueueProvider.psm1`: `New-SyncQueue`, `Add-SyncQueueJob`, `Get-SyncQueueJobs`, `Invoke-SyncQueue`, `Remove-SyncQueueJob`.
- Config `enterprise.queue.enabled/path`.
- Test: `Queue.Tests.ps1` (add/read, handler, failure, remove).

### 7.17. P9 — sharded coverage + merge (2026-12-06)

- `Run-Tests.ps1 -Shard/-ShardCount/-Coverage` chạy slice test, ghi `coverage-shard-<n>.xml`.
- `Tests/Merge-Coverage.ps1` hợp nhất XML, enforce floor từ `Tests/process-baseline.json`.
- CI: `test` 8 shard (loại ProcessMetrics), `process-metrics` job riêng, `windows-suite` 4 shard, `macos` 4 shard, `coverage` 24 shard + `coverage-merge`; giảm wall clock các job >3m.
