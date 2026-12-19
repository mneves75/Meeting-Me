# Meeting Me v2.5.0 — Empirical Hillclimb, Formal Verification & Zero-CLS Report

All numbers below were measured directly in `/Users/mneves/dev/Meeting-Me` on macOS arm64 against `v2.4.0` (`547f9d13`) as baseline.

## 1. Wire Bytes & Latency Hillclimb (`RemoteCompanionServer` + `RemoteCompanionUI`)

Measured with realistic active session payload (40 transcript lines, 8 Markdown replies, 3 concept cards, 1 screen insight, 5 slide timeline entries) plus 20 streaming SSE updates (`"A projeção assíncrona atualiza "` each tick).

| Metric | v2.4.0 (Baseline) | v2.5.0 (After) | Reduction |
| --- | ---: | ---: | ---: |
| `GET /` HTML (uncompressed) | `40,366 B` | `39,186 B` *(bilingual PT+EN)* | `-2.9%` |
| `GET /` HTML (`Accept-Encoding: gzip`) | `40,366 B` *(no gzip)* | **`10,944 B`** | **`-72.9%`** |
| `GET /` HTML (`If-None-Match` -> `304`) | `40,366 B` *(no ETag)* | **`0 B`** body | **`-100.0%`** |
| `GET /api/state` (rich session) | `13,423 B` *(no gzip)* | **`1,607 B`** *(gzip)* | **`-88.0%`** |
| 20 SSE streaming ticks | `276,020 B` *(full resend)* | **`1,902 B`** *(`event: delta`)* | **`-99.31%`** |
| **Cold session total** (HTML + state + 20 ticks) | `329,809 B` | **`14,453 B`** | **`-95.62%`** |
| **Warm session total** (`304` + state + 20 ticks) | `329,809 B` | **`3,509 B`** | **`-98.94%`** |
| Real server `304` latency (`n = 50`) | N/A | **`p50 = 0.40 ms` / `p95 = 0.68 ms`** | — |

Key changes:
- Native zero-dependency `libz` gzip/gunzip (`HTTPCompression`, with `defer { deflateEnd / inflateEnd }` and `4 MiB` gunzip safety cap).
- Representation-specific strong ETags (`htmlETag` for identity, `htmlGzipETag` for gzip) with RFC 9110 weak/list/wildcard matching and `Vary: Accept-Encoding`.
- `Cache-Control: no-cache` strictly on the unauthenticated static `GET /` shell (bfcache-friendly); `Cache-Control: no-store` strictly on all `/api/*` endpoints.
- Incremental `CompanionDelta` SSE protocol (`event: delta` with `id: <seq>`, `streamingAppend`, `transcriptAppend`, `translationsAppend`, `repliesAppend`, early-exit `0 B` on unchanged state, fallback to `event: state` when delta >= snapshot).

## 2. Slow-Network + Cache-Disabled CLS Audit (`agent-browser` + `PerformanceObserver`)

| Viewport & Flow | v2.4.0 CLS | v2.5.0 CLS | Total Shifts (incl. `hadRecentInput`) |
| --- | ---: | ---: | ---: |
| Desktop `1280×800` — slow load + live SSE + actions + error + `PT/EN` | `0.10080` | **`0.00000`** | `0.11650 -> 0.00000` (`0` entries) |
| Mobile `390×844` — slow load + live SSE + actions + error + `PT/EN` + tabs | `0.18068` | **`0.00000`** | `0.21200 -> 0.00000` (`0` entries) |
| Unauthenticated dialog load (Desktop & Mobile) | auth card jumped `dy=279px` (mobile) | **`0.00000`** | `0` entries |

Root causes eliminated:
1. Replaced full-page `#auth-screen` ↔ `#app-screen` DOM swap with a top-layer native `<dialog id="auth-dialog">` (`showModal()`) with opaque backdrop and `Escape` blocked.
2. Locked viewport shell (`height: 100dvh; overflow: hidden; display: grid`) with independent-scroll panes on desktop (`>= 900px`) and 3-tab fixed stage on mobile (`< 900px`).
3. Fixed-height feedback bar (`30px` desktop / `28px` mobile) swapping `#busy-note` and `#action-error` in place (eliminating `+49px` jump).
4. Fixed-width topbar/header/toggle/submit controls (`.conn` left-anchored `108px`, `.pane-meta` `98px` right-aligned `tabular-nums`, `#ask-submit` `76px`, `#tg-profile` `152px`, `#tg-hide` `74px`, `#act-now` `110px`, `#tg-concept` `112px`, `#tg-watch` `80px`, `#tg-zf` `82px`, `#tg-web`/`#tg-rag` `48px`, `#logout-btn` `76px`).
5. Fixed-height out-of-flow `.stream-drawer` (`top: 8px; height: 148px; overflow-y: auto`) replacing growing flow-shifting `#stream-card`.
6. Synchronous `applyStaticCopy()` initialization before first paint so no button populates after state load.
7. `overflow-anchor: none` on scroll containers and `content-visibility: auto; contain-intrinsic-size` strictly on below-the-fold items (`.reply-card:nth-child(n+4)`, `.t-line:nth-child(n+12)`).

## 3. Formal State Machines & TLA+ Model Checking (`everystate 0.4.13`)

| Spec (`specs/tla/`) | Generated | Distinct | Depth | Properties Checked | Result |
| --- | ---: | ---: | ---: | --- | --- |
| `VisualChangeGate.tla` | `636` | `137` | `21` | Safety + `SingleCutEventuallySettles` (liveness) | **PASS** |
| `StdioTransport.tla` | `22` | `7` | `4` | Safety + `CancelOrStopAlwaysTerminates` (liveness) | **PASS** |
| `ScreenWatchLifecycle.tla` | `45` | `12` | `5` | 6 safety invariants | **PASS** |
| `RemoteCompanionSession.tla` | `6,077` | `948` | `16` | Safety + `SeqMonotonic` | **PASS** |
| `InactivityAutoStop.tla` | `70` | `17` | `8` | 4 safety invariants | **PASS** |

- **Real liveness counterexample caught & fixed:** Initial `VisualChangeGate.tla` run returned `EXIT=13` (`SingleCutEventuallySettles`): continuous dirty frames reset `dwellTicks` indefinitely (animation/blinking-cursor starvation). Fixed in spec (`MaxDirtyStreak`) and Swift (`VisualChangeGate.maxMotionWaitSeconds = 6.0` + `firstChangedAt`).
- **Real execution trace conformance:** `everystate conform -trace` passes inside `InvariantPropertyTests` for `ScreenWatchLifecycle`, `InactivityAutoStop`, and `VisualChangeGate` (derived directly from live Swift struct state, including `markResumed(now:config:)` preserving `.cooldown`).

## 4. LOC, Architecture & Test Suite Performance

| Area | v2.4.0 | v2.5.0 | Delta |
| --- | ---: | ---: | ---: |
| CLI & Companion feature files (`Sources/MeetingMe`) | `5,122` LOC | `~4,490` LOC *(incl. `StdioJSONLTransport`, `HTTPCompression`, `CompanionDelta`, `ScreenWatchLifecycleState`)* | **`~-12.3%`** |
| `CodexAppServerClient.swift` | `717` LOC | `~420` LOC | `-41%` |
| `PiRPCClient.swift` | `528` LOC | `~310` LOC | `-41%` |
| `RemoteCompanionUI.swift` | `1,170` LOC | `~665` LOC *(now bilingual PT/EN + SSE delta + `<dialog>`)* | `-43%` |
| Total repo (`Sources/MeetingMe` + `Tests/MeetingMeTests`) | `25,534` LOC | `~25,400` LOC *(upstream audio/ASR/RAG preserved intact)* | honest preservation |
| `swift test --parallel --skip-build` wall time | `3.87 s` (`100` tests) | **`2.13 s`** (`109` tests incl. property + conform) | **`1.82×` faster** |

## 5. Independent Adversarial Review (`gpt-6.3-astra`, `high`) — All 9 Defects Fixed

1. **P1 (`StdioJSONLTransport.swift`):** Generation-scoped `handleProcessExit` & `stopSync` so delayed exit of process A cannot clobber process B.
2. **P1 (`StdioJSONLTransport.swift`):** `setpgid(pid, pid)` + `kill(-pgid, ...)` process-group cleanup so reparented grandchildren are terminated.
3. **P1 (`RemoteCompanionUI.swift`):** `clearSessionUI()` wipes confidential DOM on logout/401, opaque `<dialog>` backdrop, unconditional `Escape` block.
4. **P1 (`Session.swift`):** Removed duplicate `stopRecording()` call from `toggleScreenWatch()` so enable -> disable -> enable preserves `recording`.
5. **P2 (`RemoteCompanionUI.swift`):** Linearizable `fetchGen`/`resyncing`/`deltaQueue` buffering prevents snapshot-vs-delta `ABCE` overwrite (`ABCDE` proven in Chromium).
6. **P2 (`PiRPCClient.swift`):** Cancelled acknowledged prompt keeps `.cancelling` and calls `stopIfGenerationMatches` after `150ms` grace so unresponsive subprocesses terminate even with no subsequent turn.
7. **P2 (`RemoteCompanionUI.swift`):** `authenticate()` opens `#auth-dialog` on error so expired `#token=` QR URLs display the token form + error message.
8. **P3 (`RemoteCompanionServer.swift`):** Representation-specific strong ETags (`htmlETag` vs `htmlGzipETag`) prevent cross-encoding `304`.
9. **P3 (`VisualChangeGate.swift` + `InvariantPropertyTests.swift`):** `markResumed(now:config:)` preserves `.cooldown`/`.budgetCapped`, and `VisualChangeGate` conform trace reads live Swift fields rather than hardcoded states.

## 6. Dependencies & CI

- `Native/aec3/Cargo.lock`: updated `cpufeatures 0.3.1 -> 0.3.2`, `tracing 0.1.44 -> 0.1.45`, `tracing-attributes 0.1.31 -> 0.1.32`, `tracing-core 0.1.36 -> 0.1.37`, removed `once_cell 1.21.4`; rebuilt `Vendor/AEC3/MeetingMeAEC3.xcframework`. (`sonora 0.3.0` is already latest.)
- Added `.github/workflows/ci.yml` (`macos-15`, SPM cache, `concurrency.cancel-in-progress`, `everystate`, `./init.sh --lint`, `swift test --parallel`).
