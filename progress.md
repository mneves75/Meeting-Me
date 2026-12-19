# Progress — Meeting-Me `v2.4.0` (Codex App Server, Pi CLI & Live Screen Copilot)

- **Repo:** `mneves75/Meeting-Me`
- **Local path:** `/Users/mneves/dev/Meeting-Me`
- **Base commit:** `8cbd003` (`v2.3.0`)
- **Branch:** `feat/cli-runtimes-screen-watch`
- **Target version:** `v2.4.0` (build `16`)
- **Host:** macOS `27.4` arm64, Swift `6.4.4`, Xcode `27.3`
- **Spec:** [docs/LIVE_SCREEN_CLI_SPEC.md](docs/LIVE_SCREEN_CLI_SPEC.md)

## Wave 2 Milestones (`v2.4.0`)

- [x] Step 0: Branch `feat/cli-runtimes-screen-watch`, spec `docs/LIVE_SCREEN_CLI_SPEC.md`, `tests.json`, `progress.md`
- [ ] Step 1: `Domain.swift`, `InferenceRuntime.swift`, `Network.swift` (CLI providers & streaming callback)
- [ ] Step 2: `CodexAppServerClient.swift` (JSON-RPC, `codex-auto`, streaming, approval denial, zero orphans)
- [ ] Step 3: `PiRPCClient.swift` (JSONL RPC, interleaved events, multi-slash IDs, `non-ZDR` badge/toggle, zero orphans)
- [ ] Step 4: `ProviderSettings.swift` (local CLI section, runtime controls, badges)
- [ ] Step 5: `VisualChangeGate.swift`, `ScreenWatcher.swift`, `LiveCopilotEngine.swift`
- [ ] Step 6: `Session.swift`, `Shortcuts.swift`, `App.swift`, `Panels.swift`, `Preferences.swift`, `RemoteCompanionServer.swift`, `RemoteCompanionUI.swift`
- [ ] Step 7: `LiveScreenAndCLITests.swift` (unit, fake stdio, 15-frame Vision replay) + live CLI probes
- [ ] Step 8: `interrogate` adversarial review, `improve` + two-axis `code-review`, `agent-browser` E2E, Release build & codesign smoke
- [ ] Step 9: Docs (`CHANGELOG.md`, `README.md`, `AGENTS.md`, `CLAUDE.md`), merge `--no-ff` to `main`, tag `v2.4.0`, push, branch & disk cleanup

## Previous Release (`v2.3.0`)

Merged to `main` at `8cbd003`, tagged `v2.3.0` (`71` MeetingMeTests + `12` MeetingMeRAGTests passing).
