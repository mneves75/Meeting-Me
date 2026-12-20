# Meeting Me v2.7.0 · build 20

See [the privacy audit](docs/CHAT_PRIVACY_AUDIT.md) for the recording controls, editor reset, cancellation checks, and explicit context isolation.

The Floating Chat works without a meeting, uses `Models.run` with a route selector (Codex `gpt-6.3-astra`/`medium` default), supports up to 4 images per message, and adds opt-in manual region/window capture, local RAG project, and recent transcript context with visible badges. See [usage](README.md), [runtime](docs/LIVE_SCREEN_CLI_SPEC.md), [window behavior](docs/PRESENTATION_MODE_SPEC.md) and [test records](tests.json).

Distribution uses [GitHub Releases](https://github.com/mneves75/Meeting-Me/releases) and the in-app updater. The release ZIP targets Apple silicon. CI runs on macOS 26.

## Floating Chat context release (`v2.7.0`)

- [x] Multi-provider/model selector with Codex `gpt-6.3-astra`/`medium` default and multi-image support across HTTP, Codex App Server, and Pi RPC
- [x] Up to 4 pasted images, previews, removal, and validation
- [x] Explicit opt-in region/window capture, local RAG project retrieval, and recent transcript excerpts with badges and post-send reset
- [x] Prompt presets and compact collapsible bar that expands during streaming
- [x] Tests: `swift test` 112 executed / 11 optional skipped / 0 failures; `MeetingMeRAGTests` 12 passed; focused `ChatTests` 14 executed / 2 optional skipped; live Codex, synthetic UI/preset/compact indicators, local HTTP mock, and ScreenCaptureKit window capture passed
- [x] `./init.sh --tla` 5 TLA+ models passed
- [x] Docs, changelog, version bump to `2.7.0` build `20`, and test manifest updated

## Wave 3 Milestones (`v2.5.0`)

- [x] Step 1: Update `Native/aec3/Cargo.lock` + rebuild `MeetingMeAEC3.xcframework`; create `.github/workflows/ci.yml`; add `./init.sh --tla`
- [x] Step 2: Author & exhaustively verify 5 TLA+ specs in `specs/tla/` with `everystate 0.4.13` (caught & fixed animation-starvation liveness bug in `VisualChangeGate.tla`)
- [x] Step 3: Extract `StdioJSONLTransport`, refactor `CodexAppServerClient` & `PiRPCClient`, add `ScreenWatchLifecycleState` & `Updater.swift` `pt-BR` copy
- [x] Step 4: Add `HTTPCompression` (gzip/gunzip + `4 MiB` bound), representation-specific ETags (`304`, `p50 = 0.40 ms`), and `CompanionDelta` SSE protocol (`-95.62%` cold / `-98.94%` warm / `-99.31%` SSE)
- [x] Step 5: Rewrite `RemoteCompanionUI.swift` (bilingual `pt-BR`/`en-US`, native `<dialog>`, locked viewport `CLS = 0.00000` desktop & mobile, linearizable SSE resync queue, `light-dark()`, `content-visibility: auto`, IME-safe Enter, roving-tabindex tabs)
- [x] Step 6: Add `InvariantPropertyTests.swift` (seeded 500-step property checks + `everystate conform -trace`), speed up `LiveScreenAndCLITests` & `MeetingMeRAGTests` (`109` tests in `~2.1s`)
- [x] Step 7: Fix all 9 concrete defects from Codex `gpt-6.3-astra` `interrogate` + verify browser flows (`EXPIRED_QR`, `RACE_ABCDE`, `LOGOUT_WIPE`, `CLS = 0`)
- [x] Step 8: Bump `v2.5.0` (build `17`), update `docs/HILLCLIMB_V25_REPORT.md`, `CHANGELOG.md`, `README.md`, `AGENTS.md`, `CLAUDE.md`, `tests.json`, `progress.md`
- [x] Step 9: Commit, push branch, merge `--no-ff` to `main`, build & sign `dist/Meeting Me.app`, smoke test, tag `v2.5.0`, publish GitHub Release `v2.5.0`, verify live release API, delete feature branch, `./init.sh --clean`

## Remaining Manual Verification

- Interactive GUI check of macOS `27.4` menu-bar purple capture indicator disappearance on `⌃⌥M` auto-pause and Screen Recording / microphone TCC prompts during a real Zoom/Meet or proprietary presentation website session.
