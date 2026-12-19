# Changelog

All notable changes to this fork (`mneves75/Meeting-Me`) are documented here.
The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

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
