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

- `Sources/MeetingMe/App.swift`: `FloatingPanel` (`allowsKeyFocus`, `canBecomeMain = false`), `FirstMouseHostingView` (`acceptsFirstMouse = true`), `Windows` lifecycle, Dock policy (`syncActivationPolicy()`), `sharingType = .none` loop, global Carbon shortcut dispatch, `#if DEBUG` `MEETING_ME_COMPANION_SMOKE` harness.
- `Sources/MeetingMe/Domain.swift`: `Source`, `Mode`, `Action` (incl. `.explainConcept`, `.webResearch`, `.explainSlide`), `DockIcon` (clean cases only; legacy values decode safely to `Launch`), `Settings` (with backward-compatible `init(from decoder:)` via `decodeIfPresent`), `ReplyLanguages`, `SpeechLanguages`.
- `Sources/MeetingMe/Localization.swift`: `AppLanguage` (`system`, `zh`, `en`, `fr`, `es`, `ptBR`), `tr(_:en:fr:es:pt:in:)`, `L10n`.
- `Sources/MeetingMe/Conversation.swift`: `Prompt` builder (system policies, summary template, JSON delta format, `init(system:user:prior:turn:)`).
- `Sources/MeetingMe/ConceptWatcher.swift`: Pure testable `ConceptCard`, `ConceptWatchConfig`, `ConceptCandidate.normalized()`, `ConceptWatchGate`, `ConceptWatchPrompt`.
- `Sources/MeetingMe/RemoteCompanionServer.swift`: Zero-dependency `Network.framework` HTTP/1.1 + SSE server, `LocalNetworkAddress`, `QRCodeRenderer`.
- `Sources/MeetingMe/RemoteCompanionUI.swift`: Self-contained mobile-first HTML/CSS/JS companion UI (auto light/dark, strict DOM/`textContent` rendering).
- `Sources/MeetingMe/Session.swift`: App state coordinator, recording/transcription pipeline, `ask(..., overrideQuestion:forceWebSearch:forceRAGSearch:)`, Concept Watch task lifecycle, Companion server lifecycle + `80ms` fixed-window SSE throttle.
- `Sources/MeetingMe/Preferences.swift`, `Panels.swift`, `Overlay.swift`, `Shortcuts.swift`, `Updater.swift`.
- `Tests/MeetingMeTests/PresentationStealthTests.swift`: Unit, AppKit, Concept Watch, raw TCP HTTP hardening, and live `NWListener` SSE tests.
- `docs/PRESENTATION_MODE_SPEC.md`: Feature & security specification for `v2.3.0`.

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
4. **Settings compatibility:** Keep `Settings.init(from decoder:)` in sync whenever adding a field to `Settings`, and keep `JSONDecoder().decode(Settings.self, from: Data("{}".utf8))` green.
5. **Privacy defaults:** `autoCheckUpdates` defaults to `false`; no Dock icon spoofing (`Activity Monitor` / `Finder`).

## Conventions

- Follow `.swift-format` (`4` spaces, `lineLength: 116`, `OrderedImports: true`).
- Prefer `.clean` over `.trimmingCharacters(in: .whitespacesAndNewlines)` and `JSON` over `[String: Any]`.
- Keep all `tr(...)` prompts symmetric across `zh`, `en`, `fr`, `es`, `pt` (including prompt-injection guards).
- Conventional Commits, no `Co-Authored-By`. Delete scratch files before finishing.
