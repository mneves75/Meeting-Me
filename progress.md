# Progress — Meeting-Me `v2.3.0` (Presentation Stealth & Companion)

- **Repo:** `mneves75/Meeting-Me` (fork of `Zonghang-FU/Meeting-Me`, MIT)
- **Local path:** `/Users/mneves/dev/Meeting-Me`
- **Branch:** `feat/presentation-stealth-companion` (base `76d79b0`)
- **Host:** macOS `27.4` arm64, Swift `6.4.4`, Xcode `27.3`
- **Spec:** [docs/PRESENTATION_MODE_SPEC.md](docs/PRESENTATION_MODE_SPEC.md)

## Milestones

- [x] Phase 1a: Fork created, cloned, upstream remote added, branch created
- [ ] Phase 1b: Baseline `swift test` verified (running in background)
- [ ] Phase 2.1: Native `pt-BR` support + presentation study actions (`.explainConcept`, `.webResearch`, `.explainSlide`)
- [ ] Phase 2.2: Strict Zero-Focus `NSPanel`, `FirstMouseHostingView`, clean Dock policy, shortcut ID `6`
- [ ] Phase 2.3: Proactive `ConceptWatcher` engine + overlay cards + settings
- [ ] Phase 2.4: Authenticated Local LAN `RemoteCompanionServer` + mobile-first `RemoteCompanionUI` + QR pairing
- [ ] Phase 2.5: Privacy hygiene (`Updater.swift`, `autoCheckUpdates = false`, `Info.plist` pt-BR/EN, `Settings.init(from:)`)
- [ ] Phase 3: Comprehensive `PresentationStealthTests.swift` suite
- [ ] Phase 4: `improve` audit + two-axis `code-review` (Standards + Spec) + Security review + fixes
- [ ] Phase 5: Release `.app` build + codesign + real browser E2E (`agent-browser`, desktop & mobile) + app launch smoke
- [ ] Phase 6: Version bump `2.3.0` (build `15`), docs (`CHANGELOG.md`, `README.md`, `AGENTS.md`, `CLAUDE.md`), merge to `main`, push, tag, disk cleanup

## Decisions

1. **Zero-focus first:** Browser `onblur` / `document.hasFocus()` is the primary detection vector when watching a proprietary site without sharing screen. `FloatingPanel.allowsKeyFocus` defaults to `false` (`zeroFocus = true`), paired with `FirstMouseHostingView` so clicks register immediately without stealing focus.
2. **Headless Companion for full-display shares:** On macOS 15+ / 27.4, Chrome/Safari `getDisplayMedia()` uses `ScreenCaptureKit`, which can ignore `NSWindow.sharingType = .none` in full-display captures. The authenticated Local LAN Companion lets Marcus hide the Mac overlay (`⌃⌥M`) completely and follow transcript, concept cards, and Q&A from a phone/iPad.
3. **No Dock icon spoofing:** Removed Activity Monitor / Finder icon masquerading in favor of clean native icons + `NSApp.setActivationPolicy(.accessory)` when `stealth && hideDockIcon && !main.isVisible`.
4. **Backward-compatible `Settings` decoding:** Added `init(from decoder:)` with `decodeIfPresent` so both `Store.settings()` and raw `JSONDecoder().decode(Settings.self, from: "{}")` succeed with safe defaults.
