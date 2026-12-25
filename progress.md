# Meeting Me v2.9.3 · build 26

Goal: let a Mac open the downloaded app without a warning. The changes are in [CHANGELOG.md](CHANGELOG.md).

- [x] The app is signed with the hardened runtime, the microphone entitlement and a secure timestamp
- [x] The build stops if the microphone entitlement is missing
- [ ] Apple accepts the build and the ticket is stapled
- [ ] A person starts a meeting with the notarized app: microphone, system audio, echo cancellation

## Previous release v2.9.2 · build 25

Goal: release the corrections made after v2.9.1. The changes are in [CHANGELOG.md](CHANGELOG.md).

- [x] Changing auto-pause preserves a capture error, and a replaced stream reports nothing
- [x] Riva transcription withholds the NVIDIA key from encoded host names
- [x] One network address cannot take every Companion connection
- [x] CI fails without the model checker

Left out on purpose: reading attached HTML and Word files without AppKit's type detection. On macOS 27.4 AppKit
requested nothing from the network, and a fixed type refused Word files saved as RTF, DOCX or HTML.

## Evidence recorded after v2.9.1

The five `-post291` entries in [tests.json](tests.json) cover the changes in `166d980` against the
published build `b77d353`. Each names the tested commit. The Riva check used local URL parsing and
the startup check used simulated errors. Neither exercised a live service.

`updatedAt` records when the evidence entry was written. The seven original `-v291` entries use
the timestamp of `3186f52`, the commit that first recorded them. Their original test times are
unknown. Keep historical entries separate when adding results for a new commit.

## Previous release v2.9.1 · build 24

Goal: close the small problems left after v2.9.0. The changes are in [CHANGELOG.md](CHANGELOG.md); checks and their
results are in [tests.json](tests.json).

- [x] Finishing an analysis preserves the capture error
- [x] Riva transcription sends the NVIDIA key only to HTTPS subdomains of nvidia.com
- [x] Deleting a key asks first
- [x] The MLX installer checks every Python package
- [x] An unnamed Codex action discards the answer
- [x] Tests that could not fail are gone, or can fail now, with a planted fault as proof

## Previous release v2.9.0 · build 23

Goal: help with what is on the screen without sending the meeting to a search provider. Behaviour, design and limits are in
[docs/SCREEN_RESEARCH_SPEC.md](docs/SCREEN_RESEARCH_SPEC.md); checks and their results are in [tests.json](tests.json).

- [x] Research carries one reviewed query to one provider, and only cited pages count as sources
- [x] A result is accepted only for the slide, window and settings that asked for it
- [x] Automatic modes: off, suggest, local documents, web; explicit budget and state machine with a TLA+ model
- [x] Open questions
- [x] The paired phone uses the same path

- [x] Preserve static slide changes during inference and keep minimized targets selected
- [x] Bind online indexing consent to the model and endpoint, including remote Ollama
- [x] Authenticate local inference workers and pin new runtime and model downloads

## Previous release v2.8.1 · build 22.1

A SwiftSyntax inventory of v2.8.0 found 756 calls to `tr` without `pt:` across 28 files (669 distinct English strings).
All 1,085 calls now supply Portuguese. Comparing parsed arguments before and after the change confirmed that existing
translations and language selections stayed intact. The compiler rejects new calls that omit Portuguese.

The [later run on main](https://github.com/mneves75/Meeting-Me/actions/runs/51105196581/attempts/3) reached the tests on Swift 6.3.3. The build linked one package bundle and the runner expected separate targets, so zero tests ran. The v2.8.1 runner accepts both layouts and still checks the number of results per class.

## Previous release v2.8.0 · build 22

Goal: less lag, fewer bytes on the wire, less code, faster checks, without losing a feature. Every claim is measured
with `scripts/test.py --bench` (two-hour synthetic meeting, optimized build) before and after. Raw numbers live in
[docs/HILLCLIMB_V28_REPORT.md](docs/HILLCLIMB_V28_REPORT.md).

### Plan

| # | Work | Why | Done when |
|---|---|---|---|
| 1 | Tests never touch real user data; one process per test class | Every run since v2.1 overwrote the user's `settings.json` | Isolation test red, then green; optimized builds covered too |
| 2 | Dependencies to the newest safe release | Requested | Lockfile, pins and Actions bumped; each verified by running it |
| 3 | Audio meters leave `Session` | Each 100 ms audio chunk re-rendered every window | Session invalidations during audio near 0 |
| 4 | Captions redraw only what changed; settings and draft writes coalesce; meeting files decode once | Work grew with meeting length on each partial, keystroke and slider step | Bench lines drop, `testCaptionViewAlwaysShowsTheLatestText` holds |
| 5 | Companion protocol v2: one compressed stream, per-client diffs, backpressure | The full 80-line transcript was resent 8 times a second | At least 50% fewer bytes in the live-minute bench |
| 6 | Companion UI: keyed rendering, then break-ui, fix-layout-shift, mobile-native, review-animations, emil-design-eng | Buttons were rebuilt under the finger; iOS zoomed on focus | CLS 0 on slow network at phone and desktop widths, before and after interaction, except the question box growing while typing |
| 7 | Explicit state machines and TLA+ models: meeting lifecycle, companion stream | Four booleans allowed impossible combinations | everystate exhausts each model; each model has a mutation that fails |
| 8 | Past bugs become property tests; trim tests that guard nothing | Requested | Every fix in CHANGELOG has an owner test or a recorded reason |
| 9 | Delete dead code and duplicated code | Requested | Line count reported as measured |
| 10 | CI: one build, parallel checks | 2.5 min per push | Measured on GitHub |
| 11 | Reviews, security gate, release v2.8.0 | Requested | Signed ZIP downloads, verifies and launches |

Row 10 works but has no full measurement. On 2026-12-22 GitHub found a macOS runner for one job of this branch: the
models and lint, which passed in 13 seconds. The tests never started there.

Not applicable: ui-sdk, TLA-ts, Electron and Cloudflare staging (this is a native Swift app with one embedded HTML
page and no hosted backend).

Decision for the owner: upstream v3.x is now GPL-3.0-only. This fork stays on its MIT base and does not merge it.

## Previous: v2.7.0 · build 20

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
