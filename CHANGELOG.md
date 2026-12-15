---
doc_id: fusion-event/changelog
product: fusion-event
class: platform
entry: service
doc_type: changelog
title: {zh: "fusion-event 变更日志", en: "fusion-event Changelog"}
audience: engineer
status: draft
version: 0.1.0-rc.12
updated: 2026-12-15
owner: "@dahai"
source_of_truth:
  - CHANGELOG.md
  - Package.swift
---
# Changelog

## [0.1.0-rc.12] — 2026-12-15

Patch release. Relax the port-registry self-check to accept the UDS-only `port: 0` sentinel so the supervisor registration can load (issue #22, blocks [dahai80/fusion-supervisor#216](https://github.com/dahai80/fusion-supervisor/issues/216)).

### Changed
- **`start.sh` `registry_selfcheck`**: distinguishes the `port: 0` sentinel from a real TCP port. The sentinel is allowed (matches `fusion-guard` / `fusion-link` precedent in the same registry); a non-zero port still refuses to start. `FUSION_SKIP_REGISTRY_CHECK=1` escape hatch unchanged. The supervisor's `ServiceEntry` parser requires `port: u16` (serde, no default), so the sentinel is mandatory for supervisor-managed UDS services to load — the previous blanket refusal forced the supervisor-side env workaround `FUSION_SKIP_REGISTRY_CHECK=1`, which would also mask a real port misregistration.
- **`scripts/test-start-registry.sh`**: two new cases (`port: 0` sentinel passes; sentinel + bypass flag passes silently) — now 7/7.

### Verification
- `bash scripts/test-start-registry.sh`: 7/7 pass
- `swift test`: 79 passing, 10 skipped, 0 failures (no Swift changes)
- `swift-format lint`: 0 warnings
- `ci/validate_docs.py`: exit 0
- CI on `main` (this release commit): green

## [0.1.0-rc.11] — 2026-12-15

Patch release. Document the fusion-supervisor integration contract and pin the supervisor UDS probe shape so the registration cannot silently drift (issue #20).

### Added
- **Supervisor integration section** in `docs/USAGE.md`: lifecycle contract (standard `start.sh`, no `install` under supervisor), probe contract (UDS `ping` → `{"pong":true}`, NDJSON-framed), boot-ordering recommendation (fusion-event before fusion-gateway), port-registry rule (no TCP entry), and a verification runbook for the upstream registration.
- **`SupervisorProbeTests`** suite: three end-to-end UDS tests against an in-process `IPCServer`. Covers the wire shape `{"jsonrpc":"2.0","method":"ping","id":1}\n` → `result.pong == true`, the richer `event.health` diagnostics method, and the stale-socket negative case (connect() to a leftover socket file must fail so the supervisor probe reports `unreachable` rather than treating a dead file as healthy).

### Notes
- The supervisor registration itself (service list entry, `ProbeSpec::uds("/tmp/fusion-event.sock")` in `probe_map.rs`, gateway→fusion-event dependency in `dep_map.rs`) lives in the `dahai80/fusion-supervisor` repo and is tracked by [dahai80/fusion-supervisor#216](https://github.com/dahai80/fusion-supervisor/issues/216). Per the workspace governance boundary ("只能修改所在的目录和工程的代码"), fusion-event does not edit the upstream repo.

### Verification
- `swift test`: 79 passing (3 new), 10 skipped, 0 failures
- `swift-format lint`: 0 warnings
- `ci/validate_docs.py`: exit 0
- CI on `main` (this release commit): green

## [0.1.0-rc.10] — 2026-12-14

Patch release. External event-kind registry + ingestion for fusion-gateway tier-routing ops events (issue #19, companion to fusion-gateway#820–#823).

### Added
- **Reserved external kinds** (`gateway.tier.served`, `gateway.escalation.fired`, `gateway.budget.state`): added to `SystemEventType` with stable raw values; gateway owns emission, fusion-event owns transport. Schema registry with field tables: `docs/event-kinds.md`.
- **`event.publish` RPC** (external ingestion): params `type` (registered kind), `payload` (string values only — metadata-only egress-safe rule, ≤ 16 KB serialized), optional `target_path` (≤ 4096) / `timestamp` (ms, defaults to receive time). Unknown kind or non-string payload value → `-32020`. Published events flow to all subscribers, the rule engine (rules may target these kinds), and the event log.
- **`event.subscribe` `types` filter**: optional kind-string array; the connection then receives `event.notification` pushes only for those kinds. Absent/empty = all kinds (backward compatible with the frozen #346 studio contract). Unknown kind strings in the filter are ignored (logged), not rejected — subscribing to a future kind must not break the connection.
- `schema_version` 1 → 2 (additive: new kinds + publish/filter surface).

### Verification
- `swift test`: 76 passing (5 new: kind raw values/Codable, publish validation ×2, unfiltered push, types filter), 10 skipped, 0 failures
- `swift-format lint`: 0 warnings
- `ci/validate_docs.py`: exit 0
- CI on `main` (this release commit): green

## [0.1.0-rc.9] — 2026-11-16

Patch release. CI efficiency retrofit per the fusion#2 checklist (issue #16, PR #17) — no product code changes.

### Changed
- **CI concurrency cancel**: `concurrency.group = ci-${{ github.ref }}` with `cancel-in-progress: true` — superseded runs on the same branch are cancelled instead of queueing.
- **SwiftPM cache**: `actions/cache@v4` over `~/Library/Caches/org.swift.swiftpm` + `.build`, keyed on `hashFiles('Package.swift')`. The package has no external dependencies (no `Package.resolved`), so the win is the module cache and manifest parse, not dependency downloads.
- **`paths-ignore`** for `**.md` and `docs/**` on push and pull_request — docs-only changes skip the test jobs (the `docs` workflow keeps its own PR-only path filter).

### Checklist items assessed, not needed
- Test sharding via matrix: suite executes in ~12s (71 tests), far below the ~5 min threshold.
- Tiered gate / nightly full suite: full CI is ~2 min warm, nothing to split.

### Verification
- `swift test`: 71 passing, 10 skipped, 0 failures
- CI green on PR #17 (cold-cache run 15m41s incl. runner queue) and on `main` after merge
- Before/after run minutes recorded in PR #17 description + follow-up comment

## [0.1.0-rc.8] — 2026-11-07

Patch release. Documentation system adoption — no functional code changes.

### Changed
- Adopted the fusion docs-system v1.1 contract: added `docs/product-page.md`, `docs/get-started.md`, `docs/config-reference.md`, `docs/troubleshooting.md`, `docs/guides/`, `ci/validate_docs.py`, and `.github/workflows/docs.yml`; renamed `docs/api.md` to `docs/api-reference.md` (links updated); added contract frontmatter to all in-scope markdown. Grid classification: platform x service. No functional code changes.

### Verification
- `swift test`: 71 passing, 10 skipped, 0 failures
- CI on `main` (merge of PR #15): green
- Docs contract validation (`ci/validate_docs.py` via `docs.yml`): green

## [0.1.0-rc.7] — 2026-10-30

Patch release. Port-registry self-check in `start.sh` (issue #14, config governance Phase 3.3), plus three latent `start.sh` bugs the resulting E2E run surfaced — the ad-hoc `start` path had never worked on a stock macOS machine.

### Added
- **`start.sh` port-registry self-check (issue #14)**: `start` now verifies its registry status before launching. fusion-event is a UDS-only daemon — it owns no TCP port, has no `PORT` variable, and no `port-registry.yaml` entry (the registry is TCP-port-based; this issue's template assumed a port-bearing service). The register-then-start rule is therefore inverted to fit: a `port:` entry for `fusion-event` in the registry is a misregistration (the daemon must never listen on TCP) and now **refuses at start** instead of being caught late by `scripts/check-ports.py`. Semantics per the issue: missing registry file (`$FUSION_REGISTRY`, default `~/fusion/architecture/port-registry.yaml`) = warn + continue (standalone deploy); `FUSION_SKIP_REGISTRY_CHECK=1` bypasses the refusal. Extracted as `registry_selfcheck()` behind a source guard; 5-path bash test at `scripts/test-start-registry.sh` wired into CI.

### Fixed
- **`start.sh` ad-hoc start path broken on stock macOS** (found via issue #14 E2E): `setsid "$bin"` — `setsid` is util-linux, absent on stock macOS, so `start` always failed with `setsid: command not found` after building. Now `nohup` (same class of gap as the `flock` absence fixed in issue #8, rc.4).
- **Stale lock FILE wedges every future `start`**: a plain file at `$DATA_DIR.lock` (left by a legacy or crashed run — one had sat on this machine since 2026-08-28) makes `mkdir` fail while the stale-pid recovery branch never triggers (no readable `pid` inside a file), so `start` aborted with "another start.sh instance holding lock" forever. Non-directory lock paths are now removed and reclaimed with a warning.
- **Single-instance lock never actually released**: the `trap 'rmdir $lock_dir' EXIT` from issue #8 (rc.4) had two fatal flaws — the trap fires after `do_start` returns, where `local lock_dir` is out of scope (error under `set -u`), and `rmdir` on a directory containing the `pid` file always fails silently. Trap now removes the pid file first and references the global `$DATA_DIR.lock`. Verified by full start → doctor → stop cycle with lock-dir absence checked after exit.

### Verification
- `bash scripts/test-start-registry.sh`: 5/5 pass (missing registry / no entry / port entry refuses / bypass / entry without port)
- Real registry (`~/fusion/architecture/port-registry.yaml`, no fusion-event entry): self-check passes, `start` proceeds
- Full E2E: `start` → `doctor` (pass=4, `event.health` reachable) → `stop` → lock dir released
- `swift test`: 71 passing, 10 skipped, 0 failures
- CI on `main` (this release commit): green

## [0.1.0-rc.6] — 2026-10-26

Patch release. Fixes the CI pipeline, which had been red on every run since 2026-08-29 (issue #13).

### Fixed
- **CI green again (issue #13)**: every run since 2026-08-29 failed at `swift build` with *"package 'fusion-event' is using Swift tools version 6.0.0 but the installed version is 5.10.0"*. The `macos-14` runner image ships Swift 5.10 / Xcode 15.3; this package requires the Swift 6 toolchain. Both jobs (`build-and-test`, `lint`) now run on `macos-15` (Xcode 16 / Swift 6) and the Xcode-select step points at `Xcode_16`. Root cause was the toolchain mismatch from issue #13's survey — the earlier rc.5 billing block had since been resolved at the account level, exposing the toolchain failure underneath.
- **Tests compile under Swift 6.0 / macOS 15 SDK** (surfaced once CI could actually compile): four sites rejected by the runner's Swift 6.0 toolchain but accepted by newer local toolchains — `Task { self?.handleConn(...) }` in `AuditBridgeTests` / `ContextBridgeTests` / `MockStudio` (optional-chained method reference in a `Task` operation read as a strongly-transferred task-isolated value; now unwrapped with `guard let self` before spawning, closure calls the method directly) and `mach_task_self_` in `StressHarnessTests` (imported as an unsynchronized global var by the macOS 15 SDK; the file now uses `@preconcurrency import Darwin`, which suppresses exactly that reference — verified against a simulated pre-concurrency module under `swiftc -swift-version 6`).
- **CI test-count verification uses `grep`**: the verify step invoked `rg` (ripgrep), which is not preinstalled on macOS runner images — with the toolchain and test-compile issues fixed, the step still failed with `rg: command not found`. `grep -c` has identical exit semantics for the check.

### Verification
- `swift build` (debug): green
- `swift test`: 71 passing, 10 skipped, 0 failures
- CI on `main` (run for this release commit): green

## [0.1.0-rc.5] — 2026-08-29

Patch release. Public-release documentation (was unreleased on `main` since rc.4) plus a full `swift-format` cleanup that takes the codebase from 218 advisory lint warnings to 0.

### Changed
- **Public release docs**: repository transitioned to public visibility. Added bilingual README (`README.md` English default + `README_CN.md` Chinese, cross-linked). Rewrote `README.md` from an internal milestone ledger into a public-facing quick-start + architecture + integration overview (detailed internals moved to `docs/`). Refreshed stale `CLAUDE.md` (was greenfield-era, contradicted rc.4) to the current implemented state with standalone (non-monorepo) context.
- **Added docs**: `docs/USAGE.md` (customer install/run/configure/troubleshoot), `docs/architecture.md` (system design), `docs/DEVELOPMENT.md` (build/test/lint/extend/contribute).
- **PII scrub**: replaced `/Users/dahai/` example paths with `/Users/you/` in tracked docs/tests (real macOS username) ahead of the public flip. Working-tree only — git history retains the originals (username already in the GitHub handle).

### Fixed
- **swift-format advisory warnings → 0**: rc.1–rc.4 carried 213–218 `swift-format lint` advisory warnings (built-in `Indentation` / `AddLines` / `RemoveLine` suggestions on pre-existing codebase style; `lint` exits 0 so CI passed, but the noise obscured real findings). Ran `swift-format format -i -r Sources Tests` against the existing `.swift-format` config (`respectsExistingLineBreaks: true`, so line wrapping was preserved — only indentation and blank-line spacing changed, 25 files, no semantic change). `swift-format lint -r Sources Tests --configuration .swift-format` now reports 0 warnings.

### Verification
- `swift build` (debug + release): green
- `swift test`: 71 passing, 10 skipped, 0 failures
- `swift-format lint -r Sources Tests --configuration .swift-format`: 0 warnings, exit 0

### Note on external blockers (not fixable in this repo)
- **CI runs red on GitHub**: all recent `CI` workflow runs fail with *"The job was not started because recent account payments have failed or your spending limit needs to be increased."* This is an account-level billing block, not a code or workflow defect — local build/test/lint are green. Resolve in GitHub Settings → Billing & plans.
- **Issue #1 (EndpointSecurity L2/L3)**: still blocked on the Apple `endpoint-security.client` entitlement (application pending, typically weeks). No code path forward until granted.

## [0.1.0-rc.4] — 2026-08-28

Patch release. Verifies the guard chain against a real fusion-guard daemon (issue #3 CLOSED upstream), fixes a tenant_id bug discovered by that E2E test, and verifies the subscribe/push contract against fusion-studio's consumer-side implementation (issue #346).

### Fixed
- **guard chain tenant_id** (`AuditBridge.audit`): rc.3 hardcoded `tenant_id="fusion-event"`, but fusion-guard binds the local-daemon identity (uid) to `fg_store::DEFAULT_TENANT = "default"` only — any other value yields `cross-tenant audit denied (P0-1)` → RPC error -32001 → AuditBridge fail-closed. Changed to `tenant_id="default"`. Block still surfaces via `result.decision="block"` (S0), not RPC error.
- **`start.sh` single-instance lock on stock macOS** (issue #8): rc.1–rc.3 used `flock -n`, which does not exist on stock macOS (util-linux only). `start.sh start` failed with `flock: command not found`, and `set -e` + `if ! flock -n 9` turned that into the misleading "another start.sh instance holding lock" error — daemon never started on a stock macOS machine. Replaced with a `mkdir`-based directory lock (POSIX-guaranteed atomic, no external binary) plus stale-pid recovery (`rm -rf` + reclaim if the holder died without releasing, handling `SIGKILL` crashes) and a `trap 'rmdir ...' EXIT` release. Same fail-fast-if-locked semantics.

### Added
- **`E2EGuardTests.swift`** — env-gated (`FUSION_EVENT_E2E=1`) real-daemon E2E against live fusion-guard (UDS `/tmp/fusion-guard.sock`). Verifies fusion-event's own `AuditBridge.audit` code path (params build + socket call + `AuditDecision` response parse) for a benign path (→ `pass`, non-empty `audit_id`) and a malicious path (`rm -rf /` injection → `block`, non-empty `audit_id`). No cleanup: guard appends audit-chain rows (immutable ledger). Passed against real fusion-guard v0.1.1.
- **`E2ESubscribePushTests.swift`** — env-gated (`FUSION_EVENT_E2E=1`) E2E for the fusion-studio consumer contract (issue #346). Starts a real `IPCServer` in-process on a temp socket, connects a raw NDJSON UDS client (the studio `EventBridge` consumer path), and verifies the frozen push contract: `event.subscribe`→`{subscribed:true}`, `event.notification` push with `params.event{eventId,type,targetPath,timestamp,payload,nodeId}` + `params.source` for each published event, and the keepalive lifecycle (`event.heartbeat` every 15s, `event.pong` reply keeps the long-connection alive). No external daemon needed (in-process server). Both tests passed.

### Verification
- `swift build` (debug + release): green
- `swift test`: 71 passing, 10 skipped, 0 failures
- `swift-format lint`: exit 0
- **guard.audit real-daemon E2E** (issue #3 CLOSED): `FUSION_EVENT_E2E=1 swift test --filter E2EGuardTests` — both pass/block tests green against live fusion-guard
- **event.subscribe push E2E** (issue #346 implemented studio-side): `FUSION_EVENT_E2E=1 swift test --filter E2ESubscribePushTests` — subscribe ACK + notification push fields + heartbeat/pong keepalive green against in-process server
- memory + task.submit chains unchanged from rc.3 (already verified correct against upstream source)

## [0.1.0-rc.3] — 2026-08-28

Patch release. Corrects the guard-chain contract direction misjudged in rc.2.

### Fixed
- **guard chain** (issue #3 CLOSED, fusion-guard v0.1.1): AuditBridge calls `guard.audit` (direction A — upstream implemented the fusion-event D-10 frozen contract). rc.2 wrongly switched to `guard.evaluate` (direction B) after misreading upstream; verified fusion-guard v0.1.1 source exposes both `guard.evaluate` (content-scan) AND `guard.audit` (event-gate, D-10 frozen contract `{decision, reason, risk_level:int, audit_id, trigger_id}`). Reverted to `guard.audit` with correct params (`trigger_id`/`event_type`/`target_path`/`target_agent`/`payload{}`/`node_id`/`tenant_id`) and `AuditDecision` response parse. Four contract tests rewritten to the `AuditDecision` shape: pass/block/challenge/unknown-fail-closed-to-block.

### Verification
- `swift build` (debug + release): green
- `swift test`: 67 passing, 6 skipped, 0 failures
- `swift-format lint`: exit 0
- memory + task.submit chains unchanged from rc.2 (already verified correct against upstream source)
- **memory.retrieve_context real-daemon E2E** (issue #4 CLOSED, fusion-memory): added `E2EMemoryTests.swift` — env-gated (`FUSION_EVENT_E2E=1`), seeds a test Interaction via `commit` to a real fusion-memory daemon (UDS), calls fusion-event's own `ContextBridge.retrieveContext`, asserts non-empty context contains committed marker + `interaction_id` present in `memory_ids` + `cache_hit=false`, then cleans up via `delete_scope` (confirm=true). Passed against real fusion-memory + fusion-mlx embedding backend.

## [0.1.0-rc.2] — 2026-08-28

Patch release. Upstream contract alignment so all three integration chains work end-to-end. Adds CI + lint gating.

### Fixed — upstream contract alignment
- **guard chain** (issue #3, fusion-guard): AuditBridge now calls `guard.evaluate` (was `guard.audit`, which does not exist upstream). Serializes event to JSON `content` string with `content_type: "json"`, maps upstream `SafetyAction` (Allow/Preview/Redact/Block) to internal `GuardDecision` (pass/challenge/block/block), parses `risk_level` (L-string → Int) and `action_id` (was `audit_id`). Four contract tests added (MockGuard UDS server). **Note: superseded by rc.3 — fusion-guard v0.1.1 does expose `guard.audit` (D-10 contract); rc.2 misread upstream.**
- **memory chain** (issue #4 CLOSED upstream, fusion-memory): ContextBridge socket default aligned to upstream `~/.fusion-memory/fusion-memory.sock` (was `/tmp/fusion-memory.sock`). `retrieve_context` method/params/response already matched upstream contract; added missing `close()` for clean lifecycle. Three contract tests added (MockMemory UDS server): response parse, LRU cache hit, degrade-on-absent.
- **task.submit chain** (issue #250, fusion-agent-studio): Dispatcher `eventDict` now serializes `input.event` in snake_case (`event_id`, `target_path`, `node_id`) to match upstream `trigger_input.py` frozen contract (was camelCase). Regression test added. IPCServer `event.notification` push keeps camelCase (PRD + studio #346 consumer contract).

### Added
- CI workflow (`.github/workflows/ci.yml`): macos-14, build debug+release, swift test + test-count verify, swift-format lint gate.
- `.swift-format` (swift-format 603.0.0 schema): lineLength 200, 4-space indent, rules matched to existing codebase convention.
- 8 new contract tests (AuditBridge ×4, ContextBridge ×3, Dispatcher snake_case ×1). Total 66 passing (5 skipped).

### Known limitations
- EndpointSecurity privileged source still disabled — ES entitlement pending Apple approval.
- No HA / leader election — single-node only.
- Codesign/notarize not yet run — release signing credentials pending.
- 213 swift-format advisory warnings remain (built-in formatter Indentation/AddLines/RemoveLine suggestions on pre-existing codebase style; non-toggleable, lint exits 0). Not introduced by this change.

### Audit history
- rc.2 audit: 3-chain contract alignment verified against upstream sources (guard.evaluate, retrieve_context, trigger_input.py). See docs/release-signing-checklist.md.

## [0.1.0-rc.1] — 2026-08-27

First release candidate. macOS-native reactive event daemon — ecosystem perception layer.

### Features
- Event sources: FSEvents (file), NSWorkspace (process launch/terminate, sleep/wake, mount), Network (status change), Pasteboard (clipboard), EndpointSecurity skeleton (disabled — ES entitlement pending Apple approval)
- Event bus: bounded AsyncStream (8192) ingest/dispatch decouple, backpressure HIGH/NORMAL signal回流
- Rule engine: glob path match (non-backtracking state machine), debounce + throttle (per-window N), monotonic dedup high-water
- Normalizer → Dispatcher: token bucket + crash-safe outbox (atomic+fsync) + replay, idempotency keys (nodeId-scoped, LRU 10000)
- Bridges: AuditBridge (→ fusion-guard), ContextBridge (→ fusion-memory, bounded LRU cache), Dispatcher (→ fusion-agent-studio task.submit)
- IPC: JSON-RPC 2.0 over UDS, peer-uid auth, NDJSON framing, batch + notification, event.subscribe/notification, event.metrics (P50/P99 latency, counters, backpressure duration)
- Daemon lifecycle: start.sh (start/stop/status/log/doctor/install), launchd agent (KeepAlive+RunAtLoad), graceful shutdown with hard timeout + outbox drain
- Release engineering: scripts/sign.sh (codesign + notarytool + stapler, hardened runtime), entitlements (ES commented pending approval)
- Observability: MetricsCollector actor + LatencyHistogram, event.metrics RPC, os.Logger unified logging

### Tests
- 58 unit tests passing (4 stress + 1 E2E skipped by default)
- Stress harness (FUSION_EVENT_STRESS): long-run memory drift, downstream-kill outbox replay, disk-full degrade, concurrent IPC load
- E2E (FUSION_EVENT_E2E): real agent-studio daemon task.submit contract verified

### Known limitations (rc.1)
- EndpointSecurity privileged source disabled — ES entitlement (com.apple.developer.endpoint-security.client) pending Apple approval. NSWorkspace provides low-fidelity process events as degrade.
- guard.audit chain unverified — fusion-guard has no `guard.audit` method (uses `guard.evaluate` with content-scan semantics). Issue #3 filed, awaiting upstream direction.
- memory.retrieve_context chain unverified — 4 drifts vs fusion-memory `retrieve` (method/params/response/socket path). Issue #4 filed, awaiting upstream direction.
- task.submit input event field-name drift (camelCase vs snake_case) — issue #250 filed. Task still created; trigger_input parse affected.
- No HA / leader election — single-node only (A1/A2-3 deferred).
- Codesign/notarize not yet run — release signing credentials pending (see docs/release-signing-checklist.md).

### Audit history
4 audit rounds (P0-P3 + release engineering + E2E), all code-fixable items landed. See docs/audit-fixes-0827.md.
