# AGENTS.md — Meeting Me (`mneves75/Meeting-Me`)

Native macOS Swift 6 / SwiftUI / AppKit presentation & meeting assistant (forked from `Zonghang-FU/Meeting-Me`, MIT).

## Build, Test, Lint, Clean

Use `./init.sh`:
- `./init.sh` (or `./init.sh --test`): check the toolchain, the TLA+ models (if `everystate` is installed) and all tests. Tests run through `scripts/test.py`: one process per test class, all at once, and the run fails if any declared test did not execute.
- `./init.sh --tla`: check every `specs/tla/*.tla` model, then every mistake a model can make on purpose (`Fault`). A fault that breaks no property fails the run.
- `./init.sh --lint`: `swift format lint`. Rule violations fail. Line length and indentation are reported as suggestions only.
- `./init.sh --windows`: open real windows, one process and one empty temporary store per test. It takes over the screen for a few seconds.
- `./init.sh --bench`: optimized build, prints `BENCH` lines for a synthetic two-hour meeting. Compare with [the v2.8 report](docs/HILLCLIMB_V28_REPORT.md) before and after a performance change.
- `./init.sh --build`: models, tests, then `scripts/build.sh` (Release `.app` at `dist/Meeting Me.app`, optional WebRTC AEC3 build if `cargo` is installed, strict `codesign --verify`).
- `./init.sh --clean`: run `swift package clean` and clean `Vendor/AEC3/target` (if present) and `Native/aec3/target`.

Note: `scripts/build-aec3.sh` writes Cargo artifacts to `Vendor/AEC3/target` (not `Native/aec3/target`). If a build ran before the framework existed, later builds could silently leave out the echo canceller: SwiftPM caches `Package.swift`, and an incremental build does not check `canImport` again. The scripts pass `--manifest-cache none` and `Package.swift` sets a flag to prevent that. Before a release, `testEchoCancellerSuppressesDelayedEchoAndPreservesNearEndSpeech` must pass, not skip.

Tests never touch the user's files: `Store` uses a temporary folder whenever XCTest is loaded (`testStorageNeverTouchesTheUsersDocuments`). Until v2.7.1 every test run overwrote the real settings. Keep that guard working in optimized builds too.

Tests never watch the user's screen either: `ScreenWatcher.start` returns at once under XCTest (`testWatcherNeverStreamsThisScreenDuringTests`). Test processes share one identity, and macOS lets each cut off the captures of the others. A test that needs a real capture must hold the lock from `testWindowCaptureProducesJPEG`.

## Floating Chat and distribution (v2.9.0)

- `Chat.swift` owns an in-memory conversation separate from meeting storage. Attachment slots preserve paste/capture order, hold pending captures until completion, block sends while pending, and cancel on `clear()`. `ChatContext.swift` builds explicit untrusted RAG/transcript reference JSON and prompt presets. `ChatPanel.swift` + `ChatContextViews.swift` host the paste-aware AppKit editor, multi-provider route picker, manual region/window/RAG/transcript opt-ins with visible badges, up to 4 images per message, and the compact single-row bar (recording/stop and active RAG/transcript indicators stay visible) that expands only while a reply streams in. Preserve explicit submission, per-message context opt-in (cleared after success), cancellation, background-only opacity and the focus distinction from the meeting overlay. Never attach meeting data automatically.
- Transcript consent is bound to the meeting UUID and rejected if the meeting changes. Chat's window picker uses its own `ScreenWatcher.listWindows()` list and never mutates Screen Watch selections. Chat RAG is restricted to Local GGUF embeddings via the built-in loopback llama-server and built-in reranking; it rejects online embeddings and arbitrary Ollama endpoints before retrieval. `ScreenShot.captureWindow` captures a manually selected window via `SCContentFilter(desktopIndependentWindow:)`. `RAGCoordinator.retrieveForChat` scopes one indexed project. `Windows.pickChatRegion` reuses the existing manual region picker. `Prompt`/`Models.run`/`CodexAppServerClient`/`PiRPCClient` carry multi-image arrays; Codex temp images retain `0600` inside the isolated sandbox and are deleted in `defer`.
- Run `scripts/test.py ChatTests`. Set `MEETING_ME_PREVIEW` to an empty temporary directory for the synthetic meeting UI test. See [privacy checks](docs/CHAT_PRIVACY_AUDIT.md). Opt into the real-model test with `MEETING_ME_CHAT_LIVE=1` and an authenticated Codex CLI.
- Use `-R mneves75/Meeting-Me` for GitHub releases and CI. The app updater selects the arm64 ZIP and SHA-256 from the fork and installs only an app signed by Team ID `Q96FUTC5G8`. Before publishing, run `MEETING_ME_RELEASE_APP="$PWD/dist/Meeting Me.app" scripts/test.py ReliabilityTests`: installed copies refuse a release that fails it. Keep the bundle version, Codex client metadata, updater and preferences fallbacks, docs and test manifest aligned.

## Architecture & Key Files

- `Sources/MeetingMe/App.swift`: `FloatingPanel` (`allowsKeyFocus`, `canBecomeMain = false`), `FirstMouseHostingView` (`acceptsFirstMouse = true`), `Windows` lifecycle, Dock policy (`syncActivationPolicy()`), `sharingType = .none` loop, global Carbon shortcut dispatch (incl. ID `6` `⌃⌥F` and ID `7` `⌃⌥W`), `ScreenWatchQuickMenu` popover & region picker, shared `teardownSync()`. `showMain()` always reports the overlay as visible again, and a meeting that finishes starting while the app is hidden stays hidden (`WindowVisibility.tla`). `CompanionSmoke.swift` is the `#if DEBUG` harness that serves the companion with synthetic data.
- `Sources/MeetingMe/Domain.swift`: `Source`, `Mode`, `Provider` (incl. `.codexAppServer` & `.piCLI`, `isLocalCLI`), `Action` (incl. `.explainConcept`, `.webResearch`, `.explainSlide`), `ImageDetail`, `ScreenCaptureMode`, `ScreenTargetKind`, `ScreenWatchProfile`, `ScreenWatchConfig`, `DockIcon` (clean cases only; legacy values decode safely to `Launch`), `Settings`. `SettingsFile.swift` reads settings saved by any version (`Settings.decode`).
- `Sources/MeetingMe/InferenceRuntime.swift`: `CLIExecutableResolver` (GUI `.app` `PATH` enrichment), `CodexHomeResolver` (`~/bin/codex-auto home`, `stderr` discarded to `FileHandle.nullDevice`), `PiModelPolicy` (first-slash split, `normalizedComposite`, `non-ZDR` classification), `CLIProcessTermination` (recursive descendant PID cleanup via `proc_listchildpids`), `JSONLineFraming`, `JSONObjectExtractor`, `CLIErrorSanitizer`, `CLIRuntimeManager`.
- `Sources/MeetingMe/StdioJSONLTransport.swift`: Shared persistent stdio JSONL transport (`StdioTransportState`, generation-scoped exit/stop, `setpgid` process-group termination, `stopIfGenerationMatches`, `onTrace` hook).
- `Sources/MeetingMe/CodexAppServerClient.swift`: Persistent stdio JSON-RPC client for `codex app-server --listen stdio://` composed over `StdioJSONLTransport`.
- `Sources/MeetingMe/PiRPCClient.swift`: Persistent stdio JSONL RPC client for `pi --mode rpc` composed over `StdioJSONLTransport` (cancels mark restart + stop unresponsive subprocesses after `150ms` grace).
- `Sources/MeetingMe/VisualChangeGate.swift`: Pure deterministic `VisualChangeGate` (incl. `maxMotionWaitSeconds = 6.0` starvation guard, `markResumed(now:config:)` cooldown parity), `ScreenWatchLifecycleState`, and Apple Vision `VisionFeatureExtractor`.
- `Sources/MeetingMe/ScreenResearch.swift` (values, query policy, citations and the `ScreenResearchState` machine, no I/O), `ScreenResearchController.swift` (its effects), `ScreenResearchViews.swift` (its card). Read `docs/SCREEN_RESEARCH_SPEC.md` first. A research request carries the query, the answer language and fixed instructions: never add transcript, OCR, images or history to it, never fail over to another provider, and never call `Session.ask` for it. Check, show and send only the text from `ResearchQueryPolicy.visible`. No web search gets a tool that opens links from the prompt (`deepseek_read_url`). The model is `specs/tla/ScreenResearch.tla`.
- `Sources/MeetingMe/ScreenWatcher.swift`: Dual-backend `ScreenCaptureKit` watcher (`SCStream` 1 FPS with `dirtyRects` + 500ms settle heartbeat + `SCStreamDelegate`, and optional `SCScreenshotManager` 2.5s snapshot loop), `FrameGateBox` backpressure, JPEG LOD encoder.
- `Sources/MeetingMe/LiveCopilotEngine.swift`: `ScreenInsightCandidate`, `ScreenWatchPrompt` (`.presentation`, `.general`, `.codeReview`, untrusted JSON framing), rolling 10-keyframe RAM `SlideTimelineBuffer`.
- `Sources/MeetingMe/Localization.swift`: `AppLanguage` (`system`, `zh`, `en`, `fr`, `es`, `ptBR`), `tr(_:en:fr:es:pt:in:)`, `L10n`.
- `Sources/MeetingMe/Conversation.swift`: `Prompt` builder (system policies, summary template, JSON delta format, `init(system:user:prior:turn:)`) and multi-image `Message.images` / provider payload builders.
- `Sources/MeetingMe/Chat.swift`, `ChatContext.swift`, `ChatPanel.swift`, `ChatContextViews.swift`: in-memory Floating Chat, model route selector, multi-image paste, explicit RAG/transcript/region/window context with badges, presets, compact auto-expanding bar.
- `Sources/MeetingMe/ConceptWatcher.swift`: Pure testable `ConceptCard`, `ConceptWatchConfig`, `ConceptCandidate.normalized()`, `ConceptWatchGate` (reuses `JSONObjectExtractor`), `ConceptWatchPrompt`.
- `Sources/MeetingMe/RemoteCompanionServer.swift`: HTTP/1.1 and event stream server on `Network.framework`, no dependencies. `HTTPRequest.swift` parses and refuses ambiguous requests, `HTTPCompression.swift` wraps `libz`, `LocalNetwork.swift` finds the LAN address.
- `Sources/MeetingMe/CompanionProtocol.swift`: `CompanionState` holds only what the page renders. `CompanionState.Delta` is the difference between two states. Each browser has one gzip stream for the whole connection, gets the full state once and then differences against the last state sent to it, with one frame in flight, so a slow phone skips states instead of queueing them (`CompanionStream.tla`). `SessionCompanion.swift` maps commands to the session and builds the snapshot.
- `Sources/MeetingMe/RemoteCompanionUI.swift`: The whole page (`pt-BR`/`en`, light and dark). Rows are updated in place, the live answer is the last row of the answers list, errors float above the layout, and nothing moves when text or data arrives. `applyDelta` in the page is tested against Swift by running the shipped script in JavaScriptCore. Strict `textContent` rendering.
- `specs/tla/*.tla` + `.cfg`: `MeetingLifecycle`, `WindowVisibility`, `CompanionStream`, `VisualChangeGate`, `StdioTransport`, `ScreenWatchLifecycle`, `ScreenResearch`, `InactivityAutoStop`, checked by `scripts/tla.py` with `everystate 0.4.13`. Change the model with the code it names.
- `.github/workflows/ci.yml`: `macos-26`. One job checks models and lint, the other builds once and runs the tests and the window tests. Actions and `everystate` are pinned by hash.
- `Sources/MeetingMe/Session.swift`: App state coordinator, recording/transcription pipeline, `ask(...)` with live streaming and `onReset` failover clearing, Screen Watch and Concept Watch lifecycles, companion lifecycle with an `80ms` fixed-window throttle. `settingsChanged(from:)` lists what each setting affects.
- `Sources/MeetingMe/MeetingPhase.swift`: The meeting is `idle`, `preparing`, `opening`, `running` or `closing`. `recording`, `preview`, `changing` and `active` derive from it, and an illegal move traps in debug builds (`MeetingLifecycle.tla`).
- `Sources/MeetingMe/Meters.swift`: Audio levels and the clock. They change ten times a second, so they stay out of `Session`: publishing them there redraws every window.
- `Sources/MeetingMe/Network.swift`: HTTP & CLI model dispatch (`Models.list`, `Models.run`, `Models.answer` with `onDelta`, `onReset`, `URLError.cancelled` + pre-return `Task.checkCancellation()`).
- `Sources/MeetingMe/ProviderSettings.swift`, `Preferences.swift`, `Panels.swift`, `Overlay.swift`, `Shortcuts.swift`, `Updater.swift`.
- `Tests/MeetingMeTests/PresentationStealthTests.swift`, `Tests/MeetingMeTests/LiveScreenAndCLITests.swift`, `InvariantPropertyTests.swift`, `CompanionTests.swift`, `PanelWindowTests.swift`, `BenchmarkTests.swift`: unit, AppKit, CLI contract and security, Vision replay, seeded property tests, `everystate conform` traces, the companion over real sockets, and random walks over real windows.
- `docs/PRESENTATION_MODE_SPEC.md`, `docs/LIVE_SCREEN_CLI_SPEC.md`: specs. `docs/HILLCLIMB_V28_REPORT.md`: current measurements and the companion layout-shift list. `docs/HILLCLIMB_V25_REPORT.md`: history.

## Security & Platform Invariants

1. **Zero-Focus:** Never force `makeKeyAndOrderFront` / `NSApp.activate` on overlay or popovers while `settings.zeroFocus == true`. Use `FirstMouseHostingView` for panels/popovers.
2. **ScreenCaptureKit honesty:** On macOS 15+ (incl. macOS 27.4), browser `getDisplayMedia()` uses `ScreenCaptureKit` and may ignore `NSWindow.sharingType = .none` during full-display shares. Always document hiding the overlay (`⌃⌥M`) + using the LAN Companion (or sharing a single tab/window).
3. **Remote Companion auth & HTTP hardening:**
   - Ephemeral 32-byte random token in memory only (`SecRandomCopyBytes`); NEVER log or persist tokens.
   - Constant-time compare (`timingSafeEqual`). Accept `Bearer` header or `HttpOnly; SameSite=Strict` cookie only — reject `?token=...` query params.
   - Fragment pairing (`/#token=...`) stripped immediately in client JS (`history.replaceState` + `hashchange`).
   - Reject duplicate framing/auth headers, whitespace before `:`, `Transfer-Encoding`, any `Host` name other than loopback or the served LAN address, non-HTTP/mismatched `Origin`, bodies > 64 KB (`413`), headers > 8 KB (`431`).
   - Cap `maxConnections` (`64`) and `maxStreams` (`8`), with `10s` pre-SSE deadline and passive EOF watch.
   - Render all untrusted transcript/LLM output strictly via `createElement`/`createTextNode`/`textContent` (never raw `innerHTML`).
4. **CLI Runtime & Screen Watch Security Invariants (`v2.4.0`):**
   - `codex app-server`: every question gets a new thread with `isolatedDynamicTools: true`, `environments: []`, `developerInstructions: ""` and `ephemeral: true` (needs the `experimentalApi` capability). Send nothing until the reply says `isolatedDynamicTools: true`: Codex 0.175 ignores the flag and starts with every tool, MCP server and hook plus the user's `AGENTS.md`. The read-only sandbox does not replace this, it lets the model read any file without asking. Any reported item that is not text ends the process and discards the answer.
   - `codex app-server` also keeps an isolated `0700` empty temp `cwd`, `sandbox: "read-only"`, `sandboxPolicy: {"type":"readOnly","networkAccess":false}`, `approvalPolicy: "never"`, `0600` temp images written post-`thread/start` and deleted in `defer`, and unconditional denial of incoming approval `ServerRequest`s.
   - `pi --mode rpc`: always pass `--no-tools --no-extensions --no-mcp --no-skills --no-context-files --no-session` plus anti-injection `--system-prompt`; normalize multi-slash IDs via `PiModelPolicy.normalizedComposite` before checking vision metadata.
   - Zero orphan PIDs: `CLIProcessTermination.terminateSync` walks descendants via `proc_listchildpids` (which returns a **PID count**, not bytes) and tears down on stdout EOF, `stop()`, `applicationShouldTerminate`, and `applicationWillTerminate`.
   - `CodexHomeResolver`: discard `codex-auto` `stderr` to `FileHandle.nullDevice` to avoid pipe deadlocks.
   - `ScreenWatchPrompt`, `Session.askAboutSlide`, and Companion slide chips wrap OCR/slide data as untrusted JSON reference material.
   - Keep `VisualChangeGate` single-cut settle heartbeat (`pendingChange` + `evaluateIdleHeartbeat`), failed-baseline cooldown/budget tracking, and 1-char token retention intact.
5. **Settings compatibility:** Read saved settings only with `Settings.decode`. It overlays the file on the defaults at any depth, so a new field needs a default value and nothing else. Renaming or removing a stored name loses what the user saved. A field it cannot read returns to its default alone, and `Session` copies the old file to `settings-unreadable.json` before anything can replace it.
6. **Online indexing needs consent:** `RAGCoordinator` asks before it first indexes past meetings, or a project with readable files, through an online embedding service. The index file records that consent, so the automatic run after a meeting starts nothing without it. Known gap: a project scanned while it has no readable files gets its index without the question, and files added later are uploaded.
7. **Privacy defaults:** `autoCheckUpdates` defaults to `false`; `piStrictPrivacyBlockNonZDR` defaults to `false` (all models visible with `non-ZDR` badge); no Dock icon spoofing (`Activity Monitor` / `Finder`).

## Conventions

- Follow `.swift-format` (`4` spaces, `lineLength: 116`, `OrderedImports: true`).
- Prefer `.clean` over `.trimmingCharacters(in: .whitespacesAndNewlines)` and `JSON` over `[String: Any]`.
- Keep all `tr(...)` prompts symmetric across `zh`, `en`, `fr`, `es`, `pt` (including prompt-injection guards).
- Conventional Commits, no `Co-Authored-By`. Delete scratch files before finishing.
