# Meeting Me v2.6.1 · build 19

See [the privacy audit](docs/CHAT_PRIVACY_AUDIT.md) for the recording controls, editor reset and cancellation checks introduced in this patch.

The floating chat works without a meeting and shares the existing AppKit panel and Codex runtime. See [usage](README.md), [runtime](docs/LIVE_SCREEN_CLI_SPEC.md), [window behavior](docs/PRESENTATION_MODE_SPEC.md) and [test records](tests.json).

Distribution uses [GitHub Releases](https://github.com/mneves75/Meeting-Me/releases) and the in-app updater. The release ZIP targets Apple silicon. CI runs on macOS 26.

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
