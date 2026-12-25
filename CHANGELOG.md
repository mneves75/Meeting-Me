# Changelog

All notable changes to this fork (`mneves75/Meeting-Me`) are documented here.
The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [2.9.3] - 2026-12-25

Build 26 for macOS 15+ on Apple silicon.

### Changed
- The app is notarized by Apple and signed with the hardened runtime, so macOS can open a downloaded copy without the warning that Apple could not verify it. The signing identity is the same, so permissions already given stay valid.

### Development
- `scripts/build.sh` stops if the signature lacks the microphone entitlement. Without it, macOS refuses the microphone and never asks.
- `scripts/notarize.sh` notarizes the app and writes the release ZIP and its checksum. A plain `unzip` keeps the signature valid.
- Writing to a Codex or Pi process that just died fails without ending the host process. The app already ignored the signal, but a test run could end without a message. `scripts/test.py` now prints how a failed test process ended.

## [2.9.2] - 2026-12-24

Build 25 for macOS 15+ on Apple silicon.

### Fixed
- Changing auto-pause while the panel is visible preserves capture errors. Late startup errors from a replaced stream are ignored.
- Riva transcription withholds the NVIDIA key from percent-encoded hostnames. The NVIDIA host restriction applies only to Riva transcription. NIM, embeddings and reranking can send the same key to configured custom endpoints.
- One network address can no longer take every Companion connection. Each address gets at most 16 of the 64.

### Development
- CI and explicit TLA+ checks fail if `everystate` is missing.
- The echo canceller has a `fast-release` Cargo profile for local iteration. Released builds still use `release`.

## [2.9.1] - 2026-12-23

Build 24 for macOS 15+ on Apple silicon.

### Added
- The app asks before it deletes a saved key. For a custom URL, the dialog also explains that the default address will be restored. If Keychain access fails, the address stays unchanged.
- With **Allow LAN devices** on, the Companion settings say that the connection is not encrypted.

### Changed
- The installer for the MLX speech models checks every Python package against a list of checksums and stops if one does not match. It installs the same versions as 2.9.0.
- The copied pairing link is marked as confidential, so clipboard managers that respect the mark leave it out of their history.

### Fixed
- When macOS stopped the screen capture during an analysis, the status went back to normal although nothing was being watched. Completing the analysis now preserves the error.
- Speech recognition with NVIDIA Riva sent the saved NVIDIA key to any address in the settings, even without encryption. The key now goes only to HTTPS addresses at nvidia.com. A server of your own no longer receives it.
- An action that Codex reported without naming its type was ignored. The app now discards the answer, as it does for every other action.
- The documentation said that Codex runs no hooks for questions from Meeting Me. On a Mac managed by a company, it still runs the hooks that the company set up.

### Development
- Tests that could not fail are gone or rewritten, together with code that only they used. Breaking the limit of analyses per minute, for example, went unnoticed by the test meant to catch it.
- A test can no longer list or capture the real screen, which used to break the capture of another test.
- CI needs one macOS runner instead of two, and now also checks the TLA+ models against what the app does.

## [2.9.0] - 2026-12-22

Build 23 for macOS 15+ on Apple silicon. Behaviour and limits are in [docs/SCREEN_RESEARCH_SPEC.md](docs/SCREEN_RESEARCH_SPEC.md).

### Added
- **Screen research:** "Deepen" on a screen insight and "Web" on a concept show the query and the provider first. You can edit the query, send it or close it. The answer lists the pages it cites.
- **Automatic research**, off by default: suggest a query, search one local document project, or search the web with one provider chosen for it. Limited to 1 per minute and 10 per meeting unless changed. A web query that names a site waits for your approval.
- **Open questions:** questions suggested by the screen analysis stay in the panel until asked, dismissed or answered by a later slide. This adds no requests.
- **Paired phone:** the search buttons show the exact query and the provider that receives it, and send only that query. When part of that text is out of view, a tap shows it first. If the provider changed on the Mac, nothing is searched. The phone sees progress, failures, the cited pages and which insight is from the previous slide.

### Changed
- Asking something on the phone opens the Answers tab, where the answer appears.
- A manual web answer without citations is labelled as having no sources. Automatic answers without citations are discarded.
- Web search with DeepSeek no longer includes its tool that opens links from the question, because a link may come from a hostile slide.

### Fixed
- Searching the web about a slide or a concept sent the transcript, background, attachments and earlier answers to the search provider, and could repeat that with other enabled providers. It now sends the query alone, to one provider.
- Online indexing now requires approval for each project and for past meetings, including old indexes and remote Ollama servers. A different endpoint requires fresh approval.
- Removing a folder clears its indexed excerpts across models. An unavailable root folder keeps its entries during a scan. Cancelling a request preserves the previous entry.
- A static slide arriving during another analysis could be missed. Minimized windows now stay selected. A model can close only the questions it received.
- Local embedding, reranking and translation workers now require a temporary key. New downloads of llama.cpp, uv and the bundled GGUF models use fixed versions and checksums.
- A bundled embedding model chosen in an older version now uses the current catalog URL, size and checksum when downloaded. Custom model settings stay intact.
- Analyze Now could send the previous window, or the whole display, after the target changed or its window closed.
- An analysis of an earlier slide looked current. It now says "previous slide".
- Links inside answers open only when they are web pages.
- Pressing Analyze Now twice could run two captures, and the older one could win.
- With "follow the panel", moving the panel to another display kept capturing the old one.
- The in-app updater accepted an app with any valid signature. It now installs only an app signed by this developer.
- The installer for local speech models skipped the check of the `uv` download when its checksum was unavailable. It now stops.
- One setting that could not be read, such as a language or speech engine from another version, reset all settings, and the next change replaced the file. The affected top-level setting returns to its default. This can be a whole list, such as the model routes. The app names it and keeps the old file as `settings-unreadable.json`.
- The switch "Block non-ZDR models (confidential mode)" for Pi blocks only DeepSeek and OpenCode Go. Its label now says so.
- A meeting folder copied from elsewhere could make the app read and write files in another folder.
- An Azure Speech region with unusual characters could send the audio and the key to another address. It is now refused.
- A failed check of a new key could show the key if it was pasted with spaces around it.
- A stalled download of the local speech tools never ended, and the meeting did not start. It now stops after a minute without data and tries up to three more times.
- The released app contained the path of the folder it was built in. It no longer does, which also makes the download smaller.
- When macOS never answers a screen capture, the app says so after 10 seconds. The chat could not send again, and Analyze Now stayed busy.

## [2.8.1] - 2026-12-22

Build 22.1 for macOS 15+ on Apple silicon.

### Fixed
- The test runner now recognizes both the single XCTest bundle built on GitHub and the separate target bundles built by newer Swift toolchains. A missing bundle reports its name before launching XCTest.
- Choosing **Português (Brasil)** now translates 756 more labels, messages and prompts across the native app, including recording consent, file deletion and service settings. Swift now requires a Portuguese value at each `tr` call.
- Em **Português (Brasil)**, os avisos de gravação e exclusão, os ajustes dos serviços e os controles da reunião agora aparecem em português. As mensagens enviadas por serviços externos podem continuar no idioma de origem.

## [2.8.0] - 2026-12-22

Build 22 for macOS 15+ on Apple silicon. Measurements and the full list of layout fixes are in [docs/HILLCLIMB_V28_REPORT.md](docs/HILLCLIMB_V28_REPORT.md).

### Security
- **Codex could use its own tools while it answered in Meeting Me.** From v2.4.0 to v2.7.1 each question sent through Codex ran in a normal Codex session. The sandbox blocked changes to files, but the model could read any file you can read and use the servers and apps connected to your Codex, without asking. Text on a shared screen or in a transcript could have tried to trigger that. No such case is known. Codex also ran your hooks, added your personal `AGENTS.md` to the question and passed the question to your `notify` program. Now each question goes to an isolated Codex thread with none of these, and the app sends the question only after Codex confirms the isolation.
- **Codex in Meeting Me now needs Codex 0.179 or later.** Codex 0.175.0 ignores the request for isolation, so the app sends it no question. Floating Chat asks you to update. A meeting tries your next enabled model first and asks only if none answers. Versions between 0.175.0 and 0.179 were not tested.

### Changed
- **Companion:** the phone gets the full state once and then only differences, over one compressed stream. A slow connection skips intermediate states instead of falling behind. An open page from an earlier version must be reloaded.
- **Companion page:** rebuilt so that nothing moves when text, answers or errors arrive. Answers read in chat order with the live answer last. Send becomes Cancel while an answer streams. Rows keep their place, selection and focus.
- **Lag:** audio meters no longer redraw every window, live captions edit only the changed end of the text, and settings and draft writes are grouped. Codex answers start sooner, because Codex no longer starts its servers and hooks before each question.
- The meeting, window visibility and the companion stream are explicit state machines with TLA+ models. The checker also proves that a deliberate mistake in each of them is caught.
- Removing one or several meetings uses one code path. Model downloads do too.
- CI builds once, runs each test class in its own process and fails on lint rule violations. Actions and tools are pinned by hash.
- Dependencies: libc 0.2.192, mlx-audio 0.6.11, and FluidAudio 0.18.7 for optional local builds.

### Fixed
- **Running the tests overwrote the real settings and draft** of whoever ran them, in every version since 2.1. Tests now use a temporary folder, in optimized builds too. The released app never did this.
- **The app could freeze** when the Companion was turned off, or its settings changed, while it was still starting.
- Renewing the Companion QR code, or switching local network access, could fail with "Address already in use" while a phone was connected.
- A meeting removed from history or moved to the Trash no longer appears in meeting search. It stayed there until the next synchronization, and a synchronization already running could put it back.
- The app stays hidden when a meeting finishes starting after it was hidden.
- Screen Watch resumes when the main window reopens. It could stay paused.
- Document search kept only part of a word when a long paragraph had no punctuation, and ignored the end of very long code lines. Projects already indexed keep the old chunks: choose another chunk size and scan again.
- Windows stay off screen after the sharing shortcut until the same shortcut brings them back. Companion, recording and other shortcuts cannot restore them.
- The Companion server refuses to start if the system cannot produce a random token, and refuses missing or ambiguous `Host` and ambiguous `Content-Length` headers.

### Removed
- `GET /api/state` fields that the page never showed, and code nothing called.

## [2.7.1] - 2026-12-20

Build 21 for macOS 15+ on Apple silicon.

### Fixed
- Keep the Dock preference consistent across launch, dashboard, meeting, captions, chat and hidden states. The app starts as a native agent and uses accessory mode when both Stealth and Hide Dock Icon are enabled. macOS controls Force Quit visibility.
- Remove the residual border at 0% background opacity and disable native shadows on all three floating panels. Text and controls keep their opacity. Reduce Transparency forces an opaque background without changing saved settings.

## [2.7.0] - 2026-12-20

Build 20 for macOS 15+ on Apple silicon.

### Added
- **Floating Chat model selection:** the default remains Codex App Server `gpt-6.3-astra` at `medium` effort; the footer picker switches to any enabled route from Settings → Models, including local CLI routes, Ollama/OpenAI-compatible endpoints, OpenAI, Anthropic, and Gemini. Shared `Prompt` and `Models.run` paths now accept multi-image arrays for HTTP providers, Codex App Server, and Pi RPC.
- **Multi-image paste:** attach up to 4 images per message, either from multiple clipboard items in one paste or sequentially. Images are converted to JPEG up to 1,600 px with removable previews and shared validation/cap errors.
- **Explicit context attachments:** one-click manual **Region** and **Window** capture, an indexed local **RAG** project selector, and **Transcript** excerpts (last 24 non-empty lines, max 8,000 characters). Active context shows visible badges, is wrapped as untrusted reference JSON, and resets after a successful send; failures and cancellation keep the draft, images, and selections. Chat RAG uses Local GGUF embeddings via the built-in loopback llama-server and built-in reranking only; transcript consent is bound to the meeting UUID; pending captures (including region selection) are reserved, cancelled by New chat and cannot land in another conversation.
- **Quick-action prompt presets:** Explain concept, Summarize slide, and Translate to PT-BR fill the editor in the current UI language.
- **Compact collapsible bar:** collapse the panel to a 66-pt single-row bar; it expands automatically while a reply streams in and returns to the bar when complete. Errors stay expanded, and the previous expanded height is restored. Recording/stop and active RAG/transcript indicators stay visible in the compact bar.
- **Capture and context plumbing:** `ScreenShot.captureWindow` captures a manually selected window through `SCContentFilter(desktopIndependentWindow:)`; `RAGCoordinator.retrieveForChat` scopes retrieval to one project; `Windows.pickChatRegion` reuses the existing region picker.

### Changed
- Bumped the bundle and client metadata to `2.7.0` (build `20`) in `Resources/Info.plist`, `CodexAppServerClient.swift`, and `Updater.swift`; aligned READMEs, guides, specs, security notes, and the test manifest.

### Privacy and verification
- Meeting data is not attached to chat by default; region/window/RAG/transcript controls are explicit per-message opt-ins. Chat RAG never uses online embedding or reranking providers or arbitrary Ollama endpoints. Pending captures cannot leak into a new conversation. No stealth or anti-detection behavior was added; the chat window can appear in screen shares.
- Verified with `swift test` (112 tests, 11 optional skipped, 0 failures; `MeetingMeRAGTests`: 12 passed), `./init.sh --tla` (5 TLA+ models), focused `ChatTests` (14 tests, 2 optional skipped), the opt-in live Codex chat test, the synthetic meeting UI/preset/compact-indicator test, a local OpenAI-compatible HTTP mock with two images, and real ScreenCaptureKit window capture. Independent review round 1 findings (window-list isolation, transcript consent binding, pending-capture cancellation, local-only chat RAG, compact indicators, image order) were fixed and re-verified.

## [2.6.1] - 2026-12-20

Build 19 for macOS 15+ on Apple silicon.

- Keep the notice about context sent to Codex visible after replies. Localize Copy and Copied in Brazilian Portuguese.
- Show recording status and an End meeting action in Floating Chat.
- Clear undo history on New chat even if the draft was already erased.
- Retire a local Codex server on cancellation if it never acknowledges the turn. See [privacy checks](docs/CHAT_PRIVACY_AUDIT.md).

## [2.6.0] - 2026-12-20

Build 18 for macOS 15+ on Apple silicon.

- Updated the GitHub Actions runner to macOS 26 with Swift 6.2+ and everystate. Split the document search result view to keep it buildable on Xcode 26.

- Added Floating Chat for pasted text and images without starting a meeting. It uses Codex with `gpt-6.3-astra` and medium effort, streams replies and retains drafts after cancellation or failure.
- Shared the macOS floating window setup across chat, meeting and subtitles. Chat has an independent background opacity slider and respects Reduce Transparency.
- Fixed first-click editing in the chat panel and refreshed Companion visibility when switching modes.
- Removed a second Codex home lookup from model settings and corrected concurrency warnings in Companion callbacks.

## [2.5.0] - 2026-12-19

### Added
- **Unified `StdioJSONLTransport` (`Sources/MeetingMe/StdioJSONLTransport.swift`):** Shared persistent stdio JSONL transport with explicit `StdioTransportState` (`disconnected`, `handshaking`, `ready`, `turnRunning`, `cancelling`, `stopping`), generation-scoped exit/stop guards, `setpgid`/`kill(-pgid)` process-group cleanup, `stopIfGenerationMatches` cancel grace shutdown, and optional `onTrace` hook (incl. `NonJSONLine` events). Refactored `CodexAppServerClient` (`717 -> ~420` LOC) and `PiRPCClient` (`528 -> ~310` LOC) onto it while keeping all security invariants intact.
- **Formal TLA+ Specs & `everystate` Verification (`specs/tla/`):** 5 finite, deadlock-free TLA+ models (`VisualChangeGate`, `StdioTransport`, `ScreenWatchLifecycle`, `RemoteCompanionSession`, `InactivityAutoStop`) exhaustively checked by `everystate 0.4.13` via `./init.sh --tla` and CI. Fixed a real animation-starvation liveness counterexample caught by `VisualChangeGate.tla` (`MaxDirtyStreak` / `VisualChangeGate.maxMotionWaitSeconds = 6.0`).
- **Explicit `ScreenWatchLifecycleState` (`VisualChangeGate.swift` + `Session.swift`):** Pure state machine mirroring `ScreenWatchLifecycle.tla` returning explicit `.startWatcher`/`.stopWatcher`/`.none` effects.
- **Wire-Bytes & Latency Hillclimb (`RemoteCompanionServer.swift`):** Zero-dependency `libz` `HTTPCompression` (`gzip`/`gunzip` with `defer` cleanup + `4 MiB` bound), representation-specific strong ETags (`htmlETag` vs `htmlGzipETag`) with RFC 9110 weak/list/wildcard matching (`304 Not Modified`, `p50 = 0.40 ms`), `Cache-Control: no-cache` on static `GET /` (keeping `no-store` strictly on `/api/*`), `X-Companion-Seq`, and incremental `CompanionDelta` SSE frames (`event: delta`, `streamingAppend`, `*Append` arrays) achieving **`-95.62%` cold / `-98.94%` warm** wire bytes and **`-99.31%`** on 20 streaming ticks (`docs/HILLCLIMB_V25_REPORT.md`).
- **Zero-CLS Bilingual Companion UI (`RemoteCompanionUI.swift`):** Automatic `pt-BR` / `en-US` detection (`localStorage.mm_lang` -> `navigator.languages` -> `state.lang`) with instant `PT / EN` toggle, native top-layer `<dialog id="auth-dialog">` (opaque backdrop, `Escape` blocked, `clearSessionUI()` on logout/401), locked `100dvh` viewport shell with fixed-height feedback slot and fixed-height out-of-flow `.stream-drawer` (`CLS = 0.00000` at both `1280×800` and `390×844` on slow network), linearizable SSE resync queue (`fetchGen`/`resyncing`/`deltaQueue`), `light-dark()` theming, `content-visibility: auto` strictly below the fold, IME-safe Enter submit (`isComposing` + `keyCode === 229`), and roving-tabindex ARIA mobile tabs.
- **Property Tests & Faster Suite (`Tests/MeetingMeTests/InvariantPropertyTests.swift`):** Seeded deterministic PRNG property tests covering historical bugs across Waves 1–3, live `everystate conform -trace` checks for `ScreenWatchLifecycle`, `InactivityAutoStop`, and `VisualChangeGate`, RFC 9110 ETag / `Accept-Encoding` / gunzip bound tests, Pi cancel-restart tests, and marker-synchronized CLI tests (`109` tests passing in `2.13s`, `1.82×` faster than `v2.4.0`).
- **GitHub Actions CI (`.github/workflows/ci.yml`):** `macos-15` workflow with SPM `.build` cache, concurrency cancellation, `everystate`, `./init.sh --lint`, and `swift test --parallel`.

### Changed
- `Native/aec3/Cargo.lock` updated (`cpufeatures 0.3.2`, `tracing 0.1.45`, `tracing-attributes 0.1.32`, `tracing-core 0.1.37`, removed `once_cell 1.21.4`) and `Vendor/AEC3/MeetingMeAEC3.xcframework` rebuilt.
- Added full `pt-BR` translations across `Updater.swift`; bumped version to `2.5.0` (build `17`) in `Resources/Info.plist`, `Updater.swift`, `Preferences.swift`, and `CodexAppServerClient.swift`.
- `CLIProcessTermination.terminateSync` poll interval tightened (`20ms -> 2ms`) for faster shutdown reactivity.
- `CLIErrorSanitizer` `sk-` regex widened to `#"(sk-[^\s;,"']{12,})"#` after property testing exposed base64-character leaks.
- `VisualChangeGate.markResumed(now:config:)` now preserves `.cooldown` and `.budgetCapped` when resuming from hidden pause.

### Fixed (from Codex `gpt-6.3-astra` `interrogate`)
- Fixed all 9 concrete defects: generation-scoped `StdioJSONLTransport` exit/stop cleanup (P1), `setpgid` process-group orphan termination (P1), Companion logout DOM wipe + opaque backdrop + Escape block (P1), `toggleScreenWatch()` clearing `recording` flag (P1), SSE resync-vs-delta overwrite race (P2), cancelled Pi subprocess lingering in `.ready` (P2), expired `#token=` QR URL writing error to closed dialog (P2), cross-encoding ETag `304` (P3), and `VisualChangeGate` conform trace reading live Swift state + `markResumed` cooldown parity (P3).

## [2.4.0] - 2026-12-19

### Added
- **Codex App Server runtime (`CodexAppServerClient.swift`):** Persistent stdio JSON-RPC integration for `codex app-server --listen stdio://` using ChatGPT subscription auth via `~/bin/codex-auto home` (with manual `CODEX_HOME` and binary overrides in Settings), live `model/list` discovery with vision badges, `item/agentMessage/delta` real-time token streaming, `turn/interrupt` cancellation, FIFO delta-before-return ordering, and crash respawn.
- **Pi CLI runtime (`PiRPCClient.swift`):** Persistent stdio JSONL RPC integration for `pi --mode rpc` (pi.dev) running strictly sandboxed (`--no-tools --no-extensions --no-mcp --no-skills --no-context-files --no-session`), ID-matched routing across interleaved async events, first-slash splitting for multi-slash OpenRouter IDs (`PiModelPolicy.splitModelID`), `non-ZDR` badges with all models allowed by default (`piStrictPrivacyBlockNonZDR = false`) plus opt-in confidential block toggle, vision mismatch failover, sanitized `turn_end.message.stopReason == "error"` surfacing, and `abort` cancellation with clean restart flag.
- **Shared CLI Runtime & Hardening (`InferenceRuntime.swift`):** GUI `.app` `PATH` enrichment (`~/.nvm/current/bin`, `~/.bun/bin`, `/opt/homebrew/bin`, `/usr/local/bin`, `~/bin`), deadlock-free `CodexHomeResolver` (`stderr` to `FileHandle.nullDevice`), recursive descendant PID cleanup via Darwin `proc_listchildpids`, `JSONLineFraming` for arbitrary pipe fragmentation, shared `JSONObjectExtractor`, and `CLIErrorSanitizer`.
- **Live Screen Copilot (`VisualChangeGate.swift` + `ScreenWatcher.swift` + `LiveCopilotEngine.swift`):**
  - Selectable capture targets: **Window** (`SCContentFilter(desktopIndependentWindow:)`, default), **Region (ROI)**, and **Display** (excluding Meeting Me PID).
  - Dual capture backends: **`SCStream` 1 FPS** inspecting `SCStreamFrameInfo.dirtyRects` + 500ms idle settle heartbeat + `SCStreamDelegate` error handling (default), plus optional **Discrete Snapshot 2.5s** (`SCScreenshotManager.captureImage`).
  - Apple Vision `VisualChangeGate` (`VNGenerateImageFeaturePrintRequest` + `VNRecognizeTextRequest(.fast)`): motion dwell stabilization (`1.2s`), cooldown (`20s`), rolling 60s quota governor (`3/min`), flick-back deduplication preserving 1-character tokens (`Step 1` vs `Step 2`), and adaptive JPEG LOD (`.low` 1024px / `.high` 1600px on dense code/tables/low confidence).
  - Three switchable profiles (`Apresentação / Estudo`, `Assistente Geral de Tela`, `Revisão / Código`), rolling 10-keyframe in-memory **Slide Timeline**, global shortcut ID `7` (`⌃⌥W`), and **auto-pause on overlay hide (`⌃⌥M`)**.
- **Streaming UI & Companion v2.4:** Live streaming answer card with `Cancel`, pinned `Screen Insight` card (`Aprofundar` / `Dispensar`), and clickable `Slide Timeline` chips in both the floating Overlay (`Panels.swift`) and mobile-first Remote Companion (`RemoteCompanionServer.swift` + `RemoteCompanionUI.swift`, new actions `toggleScreenWatch`, `cycleScreenProfile`, `cancelAsk`, `analyzeScreenNow`, and `POST /api/screen/dismiss`).
- **Verification & Specs:** `docs/LIVE_SCREEN_CLI_SPEC.md` and `Tests/MeetingMeTests/LiveScreenAndCLITests.swift` (fake stdio JSON-RPC contract tests, 15-frame real Apple Vision replay, regression suite covering all Round-1 & Round-2 `interrogate` findings, and opt-in `MEETING_ME_LIVE_CLI_PROBES=1` live probes).

### Changed
- `Provider` adds `.codexAppServer` and `.piCLI` (`isLocalCLI`, `allowsOptionalKey`, excluded from Keychain `Secrets` list); `ProviderSettings.swift` adds `CLIRuntimeSettingsCard` and CLI options/badges inside `ModelPickerSheet`.
- `Models.list`, `Models.run`, and `Models.answer` in `Network.swift` support CLI runtimes, `InferenceRequestOptions`, streaming `onDelta`, failover `onReset`, `URLError.cancelled` mapping, and pre-return `Task.checkCancellation()`.
- `Settings` adds 10 backward-compatible fields decoded with `decodeIfPresent`; `Resources/Info.plist`, `Updater.swift`, and `Preferences.swift` bumped to `2.4.0` (build `16`).
- Extracted `JSONObjectExtractor` (shared by `ConceptWatcher` and `LiveCopilotEngine`) and `Windows.teardownSync()` in `App.swift`; removed dead `ScreenWatchProfile.shortTitle`, `SlideKeyframe.thumbnailJPEG`, `ScreenWatcher.encodeThumbnailJPEG`, and `terminateProcessSync` wrapper.

### Security
- `codex app-server`: isolated `0700` empty temp `cwd`, `ephemeral: true`, `sandbox: "read-only"`, `sandboxPolicy: {"type":"readOnly","networkAccess":false}`, `approvalPolicy: "never"`, `0600` temp images written post-`thread/start` and deleted in `defer`, unconditional denial of incoming approval `ServerRequest`s, `willRetry`/`threadId` filtering on `"error"`, and full descendant PID cleanup on stdout EOF / cancel / quit.
- `pi --mode rpc`: tools/extensions/MCP/skills/context/sessions disabled, anti-injection `--system-prompt`, normalized model ID lookup before vision checks, and strict `non-ZDR` privacy gate when enabled.
- `CLIErrorSanitizer` redacts full `Bearer` tokens (including `+`/`/`/`=`) and `x-api-key`/`x-goog-api-key`/`api_key` values.
- `ScreenWatchPrompt`, `Session.askAboutSlide`, and Companion slide chips wrap OCR/slide data as untrusted JSON reference data.

### Fixed (from `interrogate` Adversarial Reviews & Code Review)
- **Round 1 (13 proven defects):** stdout EOF leaving live CLI children, descendant orphan processes, cancel hang during `thread/start`/`new_session` retaining temp JPEGs, Codex `"error"` aborting on wrong `threadId` or `willRetry == true`, `codex-auto` 1 MiB `stderr` pipe deadlock, `CLIErrorSanitizer` Bearer/`x-api-key` leakage, Pi whitespace model ID bypassing vision guard, streaming failover concatenation (`BADOK`), single-cut `SCStream` slide switches stalling on empty `dirtyRects` (fixed with `pendingChange` + 500ms settle heartbeat), failing baseline bypassing cooldown/budget, 1-char token drop causing false `duplicate_slide`, disabling `autoPauseWhenHidden` leaving watch stuck in `pausedHidden`, and `URLError.cancelled` on last route throwing generic `Failure`.
- **Round 2 Delta Re-Check (3 concerns fixed):** Darwin `proc_listchildpids` returns PID count (not byte count — dividing by `stride` previously returned `0` for `1` child), added `try Task.checkCancellation()` before returning in `Models.answer`, and handled enabling `autoPauseWhenHidden` while overlay is already hidden.
- Fixed `toggleScreenWatch` Companion action returning `409 Conflict` when `!recording`, and `testRegressionStdoutEOF...` `waitpid` `ECHILD` check for grandchildren.

## [2.3.0] - 2026-12-19

### Added
- **Native Portuguese (`pt-BR`) support** across `AppLanguage`, `tr(_:en:fr:es:pt:in:)`, `Prompt` policies/summaries/JSON keys, `Mode`, `Source`, `Action`, `ReplyLanguages`, `Shortcuts`, `Panels`, `Preferences`, and `Info.plist` usage descriptions.
- **Presentation Study actions:**
  - `Explain Concept` (`Explicar conceito`) — concise breakdown of the active technical term/acronym (definition, practice, example/analogy, presentation link).
  - `Web Research` (`Pesquisar na web`) — one-shot forced web search for docs/benchmarks/trade-offs without mutating the persistent `Web` toggle.
  - `Explain Slide` (`Explicar slide`, default `⌃⌥E`) — vision analysis of captured slides, diagrams, tables, and code.
- **Strict Zero-Focus `NSPanel` mode (`zeroFocus = true`):**
  - `FloatingPanel.allowsKeyFocus` prevents the floating overlay and popovers from becoming key windows (`window.onblur` / `document.hasFocus()` protection for browser presentations).
  - `FirstMouseHostingView` overrides `acceptsFirstMouse(for:)` so single-click buttons work reliably without activating the app.
  - Global Carbon shortcut ID `6` (`⌃⌥F`) toggles Zero-Focus on demand; `orderOut`/`orderFrontRegardless` cycle guarantees WindowServer drops key status when re-locking.
- **Clean Dock policy (`hideDockIcon = true`):** switches to `NSApp.setActivationPolicy(.accessory)` when stealth mode is active and the main dashboard is hidden.
- **Proactive Concept Watch (`ConceptWatcher.swift`):**
  - Pure value-type `ConceptWatchGate` with deterministic clock, cooldown, min-char threshold, raw/fenced JSON parsing, case/diacritic deduplication, dismissal memory, length caps, and max-card eviction.
  - Overlay `Auto` toggle, dismissible `ConceptCardStrip` with one-click `Web` research, and Settings steppers covering the full clamped ranges (`5...300s`, `20...600` chars, `1...12` cards).
  - Active in both Online Meeting (`.both`) and In-Person (`.room`) modes.
- **Authenticated Local LAN Remote Companion (`RemoteCompanionServer.swift` + `RemoteCompanionUI.swift`):**
  - Zero-dependency `Network.framework` HTTP/1.1 + SSE server (opt-in, defaults to `127.0.0.1:17890`, optional `0.0.0.0` LAN bind).
  - Ephemeral 32-byte in-memory random token (`SecRandomCopyBytes`), constant-time comparison, `Authorization: Bearer` or `HttpOnly; SameSite=Strict` cookie auth, query-param token rejection, QR code pairing via `/#token=...` fragment (cleared immediately via `history.replaceState` + `hashchange` support).
  - Mobile-first auto light/dark web UI rendered strictly via safe DOM APIs/`textContent` (zero raw `innerHTML` XSS), live SSE state sync, concept cards, collapsible transcript, safe Markdown code blocks with Copy button, and free-text question composer.
- **Tooling & Verification:** `init.sh` (`--test`, `--lint`, `--build`, `--clean`), `docs/PRESENTATION_MODE_SPEC.md`, `tests.json`, `progress.md`, `AGENTS.md`, `CLAUDE.md`, and `Tests/MeetingMeTests/PresentationStealthTests.swift`.

### Changed
- `AppUpdater.repo` now targets `mneves75/Meeting-Me` with fallback version `2.3.0`.
- `Settings.autoCheckUpdates` defaults to `false` (manual check only; zero unsolicited polling on launch).
- `Settings` implements backward-compatible `init(from decoder:)` via `decodeIfPresent` so legacy/empty `{}` JSON decodes cleanly with all defaults.
- Replaced Dock icon spoofing (`Activity Monitor` / `Finder`) with clean native icon rendering (`Meeting Me` / `Launch`); legacy saved raw values decode safely and map to `Launch`.
- Overlay action bar uses a horizontal `ScrollView` so all actions stay accessible at the `620pt` minimum panel width.
- `Resources/Info.plist` updated to version `2.3.0` (build `15`) with bilingual pt-BR/EN permission strings.

### Security
- Enforced `RemoteCompanionServer` limits: `maxHeaderBytes = 8192` (`431`), `maxBodyBytes = 65536` (`413`), `maxActiveConnections = 64`, `maxSSEConnections = 8` (`503`), `10s` pre-SSE read deadline, `Transfer-Encoding` rejection (`501`), duplicate framing/auth header rejection (`400`), obsolete whitespace before `:` rejection (`400`), `Host` allowlist (`403`), HTTP-scheme `Origin` check (`403`), strict CSP, `X-Frame-Options: DENY`, `X-Content-Type-Options: nosniff`, `Referrer-Policy: no-referrer`, and `Cache-Control: no-store`.
- Verified XSS safety and `#token=` fragment stripping in a real Chromium browser (`agent-browser`) at desktop (`1280x800`) and mobile (`390x844`) viewports.

### Fixed
- Guarded `toggleHidden()` early return during `hideBriefly()` so Dock policy and Companion state stay synchronized.
- Guarded `conceptWatchTask` cleanup with `conceptWatchTaskID` to prevent cancelled tasks from clearing newer in-flight runs.
- Guarded `RemoteCompanionServer.start()` with `withTaskCancellationHandler` and `StartGate` to prevent orphaned `NWListener` instances on rapid enable/disable or rotation.
- Switched `Session.publishCompanionState()` from starving debounce to a fixed-window `80ms` throttle with cancellation guard.
- Added passive EOF watch on SSE connections so client disconnects immediately free slots.
- Fixed `RemoteCompanionUI` quick-action button disabling (`Array.from(...)`) and `EventSource.CLOSED` `401` re-authentication handling.
- Updated `Session.companion` handlers to return `409 Conflict` when `!recording || busy` and honor `ragSearch` payload flags.

## [2.2.1] - Upstream Base
- Forked from `Zonghang-FU/Meeting-Me` (`76d79b0`, MIT License).
