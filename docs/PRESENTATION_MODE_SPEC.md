# Presentation Mode & Stealth Companion Specification (`v2.3.0`)

Originating fork: `mneves75/Meeting-Me` (forked from `Zonghang-FU/Meeting-Me` `v2.2.1`, MIT).

## Floating Chat (v2.7.0)

The chat editor accepts keyboard focus on the first click and keeps its normal window title. Stealth also applies the legacy sharing preference to chat. It uses the shared floating panel setup with a separate background opacity control (72% by default). Reduce Transparency forces an opaque background. The panel is enumerable and can appear in screen shares. Floating order only places it above ordinary windows.

With the app visible, the local hide shortcut (default ⌃⌥M) orders the app windows off screen, cancels region selection and timed reveals, hides the status item and switches to accessory mode. Only the same local shortcut restores the UI. Reopen, Companion, recording transitions and other shortcuts cannot restore it. Recording may continue. Ordinary menu/Companion hide and brief hide do not engage this lock. A meeting that finishes starting while the app is hidden does not bring it back, and opening the main window resumes a paused Screen Watch. `specs/tla/WindowVisibility.tla` models these rules. The lock lasts for this process only.

Before sharing, confirm the windows are gone. Stop sharing before restoring them. Prefer sharing only another tab/window. Apple describes [NSWindow.SharingType.none](https://developer.apple.com/documentation/appkit/nswindow/sharingtype-swift.enum/none) as legacy. A visible window, system prompt or application list can still expose the app. There is no automatic third-party sharing detection.

Opening chat replaces the meeting panel and follows the existing screen watch auto-pause preference. Recording continues. Closing returns to the meeting overlay during a recording or to the main window when idle.

A recording indicator and End meeting action stay above the conversation during recording. End meeting invokes the existing session stop procedure and keeps chat open. New chat clears editor undo and redo history even with an empty draft.

The footer route picker lists the default Codex route (`gpt-6.3-astra`, medium) plus enabled routes from Settings → Models. Up to 4 pasted/captured images are shown as removable thumbnails in paste order. Context controls (manual region/window capture, one local RAG project with Local GGUF embeddings/built-in reranking only, recent transcript excerpts bound to the current meeting UUID) are explicit per-message opt-ins with visible badges and clear after success; no meeting data is attached by default. The collapse button switches to a 66-pt single-row bar that keeps recording/stop and active RAG/transcript indicators visible; the panel expands while a reply streams and shrinks back after completion (errors remain expanded). Manual window capture uses a chat-local window list and `SCContentFilter(desktopIndependentWindow:)` without mutating Screen Watch; region capture reuses the existing region picker. Chat itself never guarantees invisibility.

## Problem Statement

When attending an online presentation via a proprietary website in a desktop browser on macOS (15+ / 27.4 arm64), the primary browser-side detection vectors are:
1. Window focus loss (`window.onblur`, `document.hasFocus()`, `visibilitychange`) when interacting with a helper overlay.
2. Screen capture exposure if the user later shares their display via `getDisplayMedia()` / `ScreenCaptureKit` (which can ignore legacy `NSWindow.sharingType = .none` in full-display capture modes).

## Requirements

### R1 — Native Portuguese (`pt-BR`) Support & Presentation Study Actions
- Add `AppLanguage.ptBR` (`"pt-BR"`, `"Português (Brasil)"`), resolving any `pt*` preferred language to `.ptBR`.
- Extend `tr(_:en:fr:es:pt:in:)` with optional `pt: String? = nil` defaulting to `en` for zero caller breakage.
- Include `.ptBR` in `allDefaultTranslationPrompts`, `Mode.allBothMicSpeakers`, `L10n.isSwitchMessage` (`"trocado para"`, `"alternado para"`, `"mudou para"`), `Prompt.policy`, summary template, and JSON keys in `Conversation.swift`.
- Add 3 presentation-study `Action` cases:
  - `.explainConcept` (`"Explicar conceito"` / `"Explain Concept"`): explain active technical concept/acronym (definition, how it works, analogy/example, presentation link). Added to `Action.meeting`.
  - `.webResearch` (`"Pesquisar na web"` / `"Web Research"`): one-shot forced web search for authoritative docs/benchmarks/trade-offs on the active concept without mutating the persistent `webSearch` toggle. Added to `Action.meeting`.
  - `.explainSlide` (`"Explicar slide"` / `"Explain Slide"`): vision prompt decoding slide thesis, terms, charts/code, and caveats. Added to `Action.pictures`.
- Keep `SpeechLanguages.common` backwards compatible with existing tests (`CoreTests.testSpeechPacksOnlyShowCommonAndSelectedLanguages`).

### R2 — Strict Zero-Focus `NSPanel`, First-Mouse Clicks & Clean Dock Policy
- Add `Settings.zeroFocus` (default `true`) and `Settings.hideDockIcon` (default `true`).
- Add `FirstMouseHostingView<Content: View>: NSHostingView<Content>` overriding `acceptsFirstMouse(for:) -> Bool { true }` and use it in `FloatingPanel.host(_:)` and `presentProtectedPopover(...)`.
- Add `FloatingPanel.allowsKeyFocus: Bool` controlling `override var canBecomeKey: Bool { allowsKeyFocus }`. Keep `canBecomeMain == false`.
- Sync `panel.allowsKeyFocus` and `subtitles.allowsKeyFocus` to `!session.settings.zeroFocus`.
- In `presentProtectedPopover(...)`, set `menu.allowsKeyFocus = !session.settings.zeroFocus` and call `menu.orderFrontRegardless()` when `zeroFocus` is `true`.
- Add `Windows.toggleZeroFocus()` and global Carbon shortcut ID `6` (default `⌃⌥F`, no collision with `10 + index`).
- Add zero-focus lock button in `PanelHeader` and toggles in `Preferences.swift` (`AppearanceSettings`), plus an honest macOS 15+ `ScreenCaptureKit` full-display warning recommending window/tab sharing or hiding the overlay + using the Remote Companion.
- Launch as an agent with [LSUIElement](https://developer.apple.com/documentation/bundleresources/information-property-list/lsuielement). Use [accessory](https://developer.apple.com/documentation/appkit/nsapplication/activationpolicy-swift.enum/accessory) during the sharing lock or while both `stealth` and `hideDockIcon` are on, and `.regular` otherwise. This applies to the dashboard, meeting, captions, chat and hidden states. Switching windows does not change Dock membership. Accessory apps can take focus but have no app menu bar. Return to Normal mode to restore it. Keep legacy icon decoding and never impersonate another app.
- Apple’s [archived Launch Services reference](https://developer.apple.com/library/archive/documentation/General/Reference/InfoPlistKeyReference/Articles/LaunchServicesKeys.html) also describes omission from Force Quit. The current API documents Dock behavior. macOS owns the Force Quit list. Neither absence nor inclusion for every GUI app is guaranteed. Check ⌥⌘Esc separately after a cold launch and again after changing modes, reopening the dialog each time. A policy readback alone cannot establish the result.
- Meeting and captions share the saved opacity (84% by default). Chat starts at 72% independently. At 0% the shared surface draws no visible fill or stroke. All three floating windows disable native shadows and leave foreground opacity unchanged. Reduce Transparency forces an opaque surface and hides the sliders without overwriting their values.
- Run `./init.sh --windows` with synthetic data. The tests sample background, edge and foreground alpha at 2× and exercise real AppKit window transitions. Repeat with Reduce Transparency enabled to check the accessibility override.

### R3 — Proactive Concept Watch (`ConceptWatcher.swift`)
- Pure testable value types: `ConceptCard`, `ConceptWatchConfig` (`enabled = false`, `cooldownSeconds = 25`, `minNewChars = 80`, `maxCards = 5`), `ConceptCandidate`, `ConceptWatchGate` (deterministic clock injection), and `ConceptWatchPrompt`.
- Triggers asynchronously on finalized `.system` transcript lines without blocking main `ask()` requests, respecting cooldown, min chars, single in-flight guard, and cancellation on `stop()`.
- `parseCandidate(from:)` handles raw JSON and ` ```json ... ``` ` fences safely; rejects malformed output, `shouldSurface == false`, or empty `term`/`summary`.
- Deduplicates case-insensitively and diacritic-insensitively; dismissing remembers key; evicts oldest above `maxCards`.
- Overlay adds `Auto` toggle beside `Web`/`RAG` and compact dismissible cards with a `Web` button that opens the query for review (`researchConcept(_:)`).
- Settings exposes Concept Watch defaults and cooldown/min-char controls.

### R4 — Authenticated Local LAN Remote Companion (`RemoteCompanionServer.swift` + `RemoteCompanionUI.swift`)
- Built with pure Apple `Network.framework` (`NWListener`, `NWConnection`) + `Security` (`SecRandomCopyBytes`). Zero third-party dependencies.
- Opt-in settings: `remoteCompanionEnabled = false`, `remoteCompanionBindLAN = false` (defaults to `127.0.0.1`), `remoteCompanionPort: UInt16 = 17890` (supports `0` ephemeral port for tests).
- Ephemeral 32-byte cryptographically random hex token kept ONLY in memory (never logged, never persisted).
- Constant-time comparison for auth tokens. Accepts `Authorization: Bearer <token>` or `Cookie: mm_session=<token>` (`HttpOnly; SameSite=Strict; Path=/` set via `POST /api/auth`). Rejects query-param `?token=...`.
- QR code pairing URL uses fragment `/#token=<token>`; client JS strips hash immediately via `history.replaceState(null, "", "/")` and exchanges via `POST /api/auth`.
- HTTP hardening: max headers `8192` bytes (`431`), max body `65536` bytes (`413`), fragmented TCP assembly, `Cache-Control: no-store`, `X-Content-Type-Options: nosniff`, `X-Frame-Options: DENY`, `Referrer-Policy: no-referrer`, strict CSP on `GET /`. `Host` must name loopback or, in LAN mode, the served address, `POST` needs the same origin or none.
- Endpoints: `GET /` (unauthenticated static shell, zero session data/token), `GET /health`, `POST /api/auth`, `POST /api/logout`, `GET /api/state`, `GET /api/events`, `POST /api/ask`, `POST /api/research` (reviewed query and target), `POST /api/action` (strict allowlist), `POST /api/concepts/dismiss`, `POST /api/screen/dismiss`.
- `GET /api/events` (v2.8.0): `text/event-stream`, compressed as one gzip stream when the browser accepts it. The first event, `state`, is the whole `CompanionState`. Every later event is a difference, `{"set":{field:value},"more":"answer text to append","lists":{"transcript":[skip,keep,[rows]]}}`, where a list becomes `old[skip ..< skip + keep] + rows`. The server keeps the last state sent to each browser and sends the next difference only after the previous frame was accepted, so a slow link skips intermediate states. At most 8 streams and 64 connections.
- Page: light/dark, `textContent` rendering only, sign-in dialog, quick actions, context cards, transcript, answers in chat order with the live answer last, and a question composer whose Send button becomes Cancel while an answer streams.
- Stop server cleanly on `applicationWillTerminate`.

### R5 — Privacy Hygiene & Release Metadata
- `Updater.swift`: point `repo` to `"mneves75/Meeting-Me"`, fallback version `"2.3.0"`.
- `Settings.autoCheckUpdates` defaults to `false` (manual check only).
- `Resources/Info.plist`: version `2.3.0` (build `15`), clean pt-BR/EN permission descriptions, `LSMinimumSystemVersion` `15.0`.
- `Settings` decodes cleanly from minimal legacy JSON (`{}`) with expected defaults.
