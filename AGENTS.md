# AGENTS.md — Meeting Me (`mneves75/Meeting-Me`)

Native macOS Swift 6 / SwiftUI / AppKit presentation & meeting assistant (forked from `Zonghang-FU/Meeting-Me`, MIT).

## Build, Test, Lint, Clean

Use `./init.sh`:
- `./init.sh` (or `./init.sh --test`): check toolchain and run `swift test` (`MeetingMeTests` + `MeetingMeRAGTests`).
- `./init.sh --lint`: run `swift format lint --configuration .swift-format --recursive Sources Tests` (if available) + `swift build`.
- `./init.sh --build`: run `swift test` and `scripts/build.sh` (Release `.app` at `dist/Meeting Me.app`, optional WebRTC AEC3 build if `cargo` is installed, strict `codesign --verify`).
- `./init.sh --clean`: run `swift package clean` and clean `Vendor/AEC3/target` (if present) and `Native/aec3/target`.

Note: `scripts/build-aec3.sh` writes Cargo artifacts to `Vendor/AEC3/target` (not `Native/aec3/target`).

## Architecture & Key Files

- `Sources/MeetingMe/App.swift`: `FloatingPanel` (`allowsKeyFocus`, `canBecomeMain = false`), `FirstMouseHostingView` (`acceptsFirstMouse = true`), `Windows` lifecycle, Dock policy (`syncActivationPolicy()`), `sharingType = .none` loop, global Carbon shortcut dispatch (incl. ID `6` `⌃⌥F` and ID `7` `⌃⌥W`), `ScreenWatchQuickMenu` popover & region picker, shared `teardownSync()`, `#if DEBUG` `MEETING_ME_COMPANION_SMOKE` harness.
- `Sources/MeetingMe/Domain.swift`: `Source`, `Mode`, `Provider` (incl. `.codexAppServer` & `.piCLI`, `isLocalCLI`), `Action` (incl. `.explainConcept`, `.webResearch`, `.explainSlide`), `ImageDetail`, `ScreenCaptureMode`, `ScreenTargetKind`, `ScreenWatchProfile`, `ScreenWatchConfig`, `DockIcon` (clean cases only; legacy values decode safely to `Launch`), `Settings` (with backward-compatible `init(from decoder:)` via `decodeIfPresent`).
- `Sources/MeetingMe/InferenceRuntime.swift`: `CLIExecutableResolver` (GUI `.app` `PATH` enrichment), `CodexHomeResolver` (`~/bin/codex-auto home`, `stderr` discarded to `FileHandle.nullDevice`), `PiModelPolicy` (first-slash split, `normalizedComposite`, `non-ZDR` classification), `CLIProcessTermination` (recursive descendant PID cleanup via `proc_listchildpids`), `JSONLineFraming`, `JSONObjectExtractor`, `CLIErrorSanitizer`, `CLIRuntimeManager`.
- `Sources/MeetingMe/CodexAppServerClient.swift`: Persistent stdio JSON-RPC client for `codex app-server --listen stdio://` (`0700` sandbox cwd, `ephemeral: true`, `read-only` sandboxPolicy, `0600` temp image cleanup, unconditional approval `ServerRequest` denial, `item/agentMessage/delta` streaming, `turn/interrupt`, `willRetry`/`threadId` filtering, EOF/descendant cleanup).
- `Sources/MeetingMe/PiRPCClient.swift`: Persistent stdio JSONL RPC client for `pi --mode rpc` (`--no-tools --no-extensions --no-mcp --no-skills --no-context-files --no-session`, `id`-matched response routing across interleaved events, normalized vision check, `non-ZDR` opt-in gate, `turn_end.message.stopReason == "error"` surfacing, `abort` + restart flag).
- `Sources/MeetingMe/VisualChangeGate.swift`: Pure deterministic `VisualChangeGate` (`pendingChange` + `evaluateIdleHeartbeat` for single-cut static slide switches, dwell/cooldown/60s budget cap incl. failed baselines, 1-char-preserving `OCRMetrics.tokenize`, dense technical LOD escalation) + Apple Vision `VisionFeatureExtractor`.
- `Sources/MeetingMe/ScreenWatcher.swift`: Dual-backend `ScreenCaptureKit` watcher (`SCStream` 1 FPS with `dirtyRects` + 500ms settle heartbeat + `SCStreamDelegate`, and optional `SCScreenshotManager` 2.5s snapshot loop), `FrameGateBox` backpressure, JPEG LOD encoder.
- `Sources/MeetingMe/LiveCopilotEngine.swift`: `ScreenInsightCandidate`, `ScreenWatchPrompt` (`.presentation`, `.general`, `.codeReview`, untrusted JSON framing), rolling 10-keyframe RAM `SlideTimelineBuffer`.
- `Sources/MeetingMe/Localization.swift`: `AppLanguage` (`system`, `zh`, `en`, `fr`, `es`, `ptBR`), `tr(_:en:fr:es:pt:in:)`, `L10n`.
- `Sources/MeetingMe/Conversation.swift`: `Prompt` builder (system policies, summary template, JSON delta format, `init(system:user:prior:turn:)`).
- `Sources/MeetingMe/ConceptWatcher.swift`: Pure testable `ConceptCard`, `ConceptWatchConfig`, `ConceptCandidate.normalized()`, `ConceptWatchGate` (reuses `JSONObjectExtractor`), `ConceptWatchPrompt`.
- `Sources/MeetingMe/RemoteCompanionServer.swift`: Zero-dependency `Network.framework` HTTP/1.1 + SSE server (incl. `/api/screen/dismiss`, `toggleScreenWatch`, `cycleScreenProfile`, `cancelAsk`, `analyzeScreenNow`), `LocalNetworkAddress`, `QRCodeRenderer`.
- `Sources/MeetingMe/RemoteCompanionUI.swift`: Self-contained mobile-first HTML/CSS/JS companion UI (auto light/dark, strict DOM/`textContent` rendering, live streaming card + cancel, Screen Insight card, Slide Timeline JSON-wrapped chips).
- `Sources/MeetingMe/Session.swift`: App state coordinator, recording/transcription pipeline, `ask(..., overrideQuestion:forceWebSearch:forceRAGSearch:)` with live streaming & `onReset` failover clearing, Screen Watch auto-pause/resume lifecycle, Concept Watch task lifecycle, Companion server lifecycle + `80ms` fixed-window SSE throttle.
- `Sources/MeetingMe/Network.swift`: HTTP & CLI model dispatch (`Models.list`, `Models.run`, `Models.answer` with `onDelta`, `onReset`, `URLError.cancelled` + pre-return `Task.checkCancellation()`).
- `Sources/MeetingMe/ProviderSettings.swift`, `Preferences.swift`, `Panels.swift`, `Overlay.swift`, `Shortcuts.swift`, `Updater.swift`.
- `Tests/MeetingMeTests/PresentationStealthTests.swift`, `Tests/MeetingMeTests/LiveScreenAndCLITests.swift`: Unit, AppKit, Concept Watch, CLI RPC contract & security tests, 15-frame Apple Vision replay, regression suite for all Round-1/Round-2 `interrogate` findings, and opt-in live CLI probe (`MEETING_ME_LIVE_CLI_PROBES=1`).
- `docs/PRESENTATION_MODE_SPEC.md`, `docs/LIVE_SCREEN_CLI_SPEC.md`: Specifications for `v2.3.0` and `v2.4.0`.

## Security & Platform Invariants

1. **Zero-Focus:** Never force `makeKeyAndOrderFront` / `NSApp.activate` on overlay or popovers while `settings.zeroFocus == true`. Use `FirstMouseHostingView` for panels/popovers.
2. **ScreenCaptureKit honesty:** On macOS 15+ (incl. macOS 27.4), browser `getDisplayMedia()` uses `ScreenCaptureKit` and may ignore `NSWindow.sharingType = .none` during full-display shares. Always document hiding the overlay (`⌃⌥M`) + using the LAN Companion (or sharing a single tab/window).
3. **Remote Companion auth & HTTP hardening:**
   - Ephemeral 32-byte random token in memory only (`SecRandomCopyBytes`); NEVER log or persist tokens.
   - Constant-time compare (`timingSafeEqual`). Accept `Bearer` header or `HttpOnly; SameSite=Strict` cookie only — reject `?token=...` query params.
   - Fragment pairing (`/#token=...`) stripped immediately in client JS (`history.replaceState` + `hashchange`).
   - Reject duplicate framing/auth headers, whitespace before `:`, `Transfer-Encoding`, invalid `Host`, non-HTTP/mismatched `Origin`, bodies > 64 KB (`413`), headers > 8 KB (`431`).
   - Cap `activeConnections` (`64`) and `sseConnections` (`8`), with `10s` pre-SSE deadline and passive EOF watch.
   - Render all untrusted transcript/LLM output strictly via `createElement`/`createTextNode`/`textContent` (never raw `innerHTML`).
4. **CLI Runtime & Screen Watch Security Invariants (`v2.4.0`):**
   - `codex app-server`: always run with `ephemeral: true`, isolated `0700` empty temp `cwd`, `sandbox: "read-only"`, `sandboxPolicy: {"type":"readOnly","networkAccess":false}`, `approvalPolicy: "never"`, `0600` temp images written post-`thread/start` and deleted in `defer`, and unconditional denial of incoming approval `ServerRequest`s.
   - `pi --mode rpc`: always pass `--no-tools --no-extensions --no-mcp --no-skills --no-context-files --no-session` plus anti-injection `--system-prompt`; normalize multi-slash IDs via `PiModelPolicy.normalizedComposite` before checking vision metadata.
   - Zero orphan PIDs: `CLIProcessTermination.terminateSync` walks descendants via `proc_listchildpids` (which returns a **PID count**, not bytes) and tears down on stdout EOF, `stop()`, `applicationShouldTerminate`, and `applicationWillTerminate`.
   - `CodexHomeResolver`: discard `codex-auto` `stderr` to `FileHandle.nullDevice` to avoid pipe deadlocks.
   - `ScreenWatchPrompt`, `Session.askAboutSlide`, and Companion slide chips wrap OCR/slide data as untrusted JSON reference material.
   - Keep `VisualChangeGate` single-cut settle heartbeat (`pendingChange` + `evaluateIdleHeartbeat`), failed-baseline cooldown/budget tracking, and 1-char token retention intact.
5. **Settings compatibility:** Keep `Settings.init(from decoder:)` in sync whenever adding a field to `Settings`, and keep `JSONDecoder().decode(Settings.self, from: Data("{}".utf8))` green.
6. **Privacy defaults:** `autoCheckUpdates` defaults to `false`; `piStrictPrivacyBlockNonZDR` defaults to `false` (all models visible with `non-ZDR` badge); no Dock icon spoofing (`Activity Monitor` / `Finder`).

## Conventions

- Follow `.swift-format` (`4` spaces, `lineLength: 116`, `OrderedImports: true`).
- Prefer `.clean` over `.trimmingCharacters(in: .whitespacesAndNewlines)` and `JSON` over `[String: Any]`.
- Keep all `tr(...)` prompts symmetric across `zh`, `en`, `fr`, `es`, `pt` (including prompt-injection guards).
- Conventional Commits, no `Co-Authored-By`. Delete scratch files before finishing.
