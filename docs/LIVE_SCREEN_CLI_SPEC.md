# Live Screen Copilot & Local CLI Runtimes Specification (`v2.4.0`)

## Floating Chat extension (v2.7.0)

`Chat.send` uses the selected enabled route through the shared `Models.run` dispatcher. The default synthetic route is Codex App Server with `gpt-6.3-astra` and `medium` effort; other configured providers/local CLI routes use their own model IDs. It does not start recording or attach meeting data unless the user explicitly enables context for that message. The previous ten complete text exchanges fit within a 48,000-byte UTF-8 budget. Cancellation or a provider failure keeps the draft, images and context selections, and stale replies cannot advance the conversation.

The chat accepts up to 4 pasted images per message (multiple clipboard items in one paste, or sequential pastes), each up to 64 MiB, converted to JPEG up to 1,600 px on the long edge with previews up to 240 px. Multi-image payloads are encoded into OpenAI Chat Completions/Responses, Anthropic, Gemini, Codex `localImage` items and Pi `images`. Existing ephemeral Codex turns create one `0600` temporary file per image and remove all of them in `defer`; Pi keeps its sandboxed no-tools RPC flags. Provider processing is subject to the selected account's policies.

Explicit context: `Região`/`Region`, `Janela`/`Window`, `RAG`, and `Transcrição`/`Transcript` buttons add visible badges and are cleared after a successful send. Region and window captures are manual; region uses the shared picker and window uses `ScreenShot.captureWindow` with `SCContentFilter(desktopIndependentWindow:)` over a chat-local window list that does not alter Screen Watch. Pending attachment slots preserve order, block sending while in flight and are cancelled by New chat. RAG calls `RAGCoordinator.retrieveForChat` for one indexed project using only Local GGUF embeddings via the built-in loopback llama-server and built-in reranking; online embeddings and arbitrary Ollama endpoints are rejected. Transcript takes the most recent 24 non-empty lines within 8,000 characters and is bound to the current meeting UUID. Context is serialized as untrusted JSON inside the user prompt with an explicit ignore-instructions guard; nothing is sent when no context is selected. See [privacy checks](CHAT_PRIVACY_AUDIT.md).

## 1. Goals

Add two zero-API-key local CLI runtimes and an event-driven multimodal screen copilot to **Meeting Me** (`macOS 15+`, tested on macOS `27.4` arm64, Swift `6.4.4`):

1. **Codex App Server (`codex app-server --listen stdio://`)**: Uses the user's ChatGPT subscription via `~/bin/codex-auto home` (with manual `CODEX_HOME` and binary path overrides), live `model/list` discovery, streaming `item/agentMessage/delta`, `turn/interrupt`, and strict read-only anti-injection sandboxing.
2. **Pi CLI (`pi --mode rpc`)**: Uses `pi.dev` multi-provider RPC with tools/extensions/MCP/skills/context/sessions disabled, live `get_available_models` discovery (showing vision and `non-ZDR` badges; all models allowed by default, with an opt-in switch that blocks the badged ones), streaming `text_delta` updates, and `abort` cancellation.
3. **Live Screen Copilot (`ScreenWatcher` + `VisualChangeGate` + `LiveCopilotEngine`)**:
   - Capture targets: **Window** (`SCContentFilter(desktopIndependentWindow:)`, default), **Region (ROI)**, and **Display** (excluding Meeting Me PID).
   - Capture backends: **`SCStream` 1 FPS** inspecting `SCStreamFrameInfo.dirtyRects` (default) and optional **Discrete Snapshot 2.5s** (`SCScreenshotManager.captureImage`).
   - **Auto-Pause when overlay is hidden (`⌃⌥M`)**: Tears down `SCStream` immediately when hidden so macOS removes the menu-bar capture indicator during full-display sharing.
   - Assistance profiles: `Apresentação / Estudo` (default), `Assistente Geral de Tela`, and `Revisão / Código`.
   - Rolling 10-keyframe in-memory **Visual Slide Timeline** fused with live transcript (never persisted automatically).

## 2. Empirically Verified Wire Contracts

### 2.1 `codex app-server` (`codex-cli 0.179.0`)

- Spawn: `<codex> app-server --listen stdio://` with enriched `PATH` (`~/.nvm/current/bin`, `~/.bun/bin`, `/opt/homebrew/bin`, `/usr/local/bin`, `~/bin`) and `CODEX_HOME` resolved from `~/bin/codex-auto home` (when enabled) or custom path.
- Note: Responses and notifications omit `"jsonrpc"` and interleave async notifications (`remoteControl/status/changed`, `account/updated`, `thread/started`, `item/started`, etc.). Match RPC responses strictly by `id`.
- Handshake:
  1. `{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"clientInfo":{"name":"meeting-me","version":"2.9.3"},"capabilities":{"experimentalApi":true}}}`
  2. Notification `{"jsonrpc":"2.0","method":"initialized","params":{}}`
- Discovery: `model/list` returns `result.data` (fallback `result.models`) with `id`, `model`, `displayName`, `inputModalities` (`"image"` -> vision), `hidden`.
- Turn start:
  - `thread/start`: `approvalPolicy: "never"`, `baseInstructions`, `cwd` (empty `0700` temp dir), `ephemeral: true`, `model`, `sandbox: "read-only"`, and the isolation fields `isolatedDynamicTools: true`, `environments: []`, `developerInstructions: ""`.
  - The reply must contain `isolatedDynamicTools: true`. Otherwise the client stops the process and asks for Codex 0.179 or later. Codex 0.175.0 accepts the request, ignores the flag and keeps every tool.
  - `turn/start`: `threadId`, `effort`, `approvalPolicy: "never"`, `sandboxPolicy: {"type":"readOnly","networkAccess":false}`, optional `outputSchema`, `input` array containing `{"type":"text","text":"..."}` and up to 4 `{"type":"localImage","path":"/abs/0600.jpg","detail":"low"|"high"}` items.
- Streaming: `item/agentMessage/delta` (`params.delta`); completion on `turn/completed` (`params.turn.status`, fallback text from `params.turn.items`).
- Cancellation uses `turn/interrupt` with `{"threadId":"...","turnId":"..."}` once a turn ID is available. The caller awaits `turn/start` directly. If cancelled while awaiting the ID, it stops the local server before releasing the serial gate. A stream buffers completion if a notification arrives before the caller resumes. This cannot retract content already delivered to the provider.

### 2.2 `pi --mode rpc` (`pi 1.10.0`)

- Spawn: `<pi> --mode rpc --no-tools --no-extensions --no-mcp --no-skills --no-context-files --no-session --system-prompt "<policy>"` with enriched `PATH`.
- Note: Async events (`thinking_level_changed`, `agent_start`, etc.) can interleave BEFORE the matching `{"id":"...","type":"response"}`. Always route by `type == "response"` + `id`.
- Composite model ID: `"\(provider)/\(id)"`. Split on the **first** `"/"` ONLY (e.g., `openrouter/~anthropic/claude-sonnet-latest`).
- Commands: `get_available_models`, `new_session`, `set_model`, `set_thinking_level`, `prompt` (`message`, optional `images: [{"type":"image","mimeType":"image/jpeg","data":"<base64>"}]` repeated per attached image), `abort`.
- Streaming: `message_update` where `assistantMessageEvent.type == "text_delta"` -> `assistantMessageEvent.delta`.
- Turn settlement: `turn_end` carries `message.stopReason` (`"stop" | "error" | "aborted"`) and `message.errorMessage` (note: `prompt` acks `success: true` before upstream auth/provider errors). Settle on `agent_end`.

## 3. Threat Model & Security Invariants

1. **Visual Prompt Injection Defense**:
   - All OCR text, screenshots, slide timelines, and transcripts are wrapped as untrusted JSON reference data.
   - `codex app-server`: a new isolated thread per question, without tools, MCP servers, personal hooks, `notify` or the user's `AGENTS.md`, confirmed by Codex before the question is sent. A company's managed hooks still run in it. Any item other than `userMessage`, `agentMessage`, `reasoning`, `plan` or `contextCompaction`, or one without a type, ends the process and discards the answer. Below that, `ephemeral: true`, `sandbox: "read-only"`, `sandboxPolicy: {"type":"readOnly","networkAccess":false}`, `approvalPolicy: "never"`, empty `0700` temp `cwd`, and immediate unconditional denial of any incoming server approval `ServerRequest` (`item/commandExecution/requestApproval`, `item/fileChange/requestApproval`, `applyPatchApproval`, `execCommandApproval`, `permissions/requestApproval`, etc.).
   - `pi --mode rpc`: `--no-tools --no-extensions --no-mcp --no-skills --no-context-files --no-session`.
2. **Temp File Hygiene**: Codex `localImage` files are written with mode `0600` inside an isolated `0700` temp dir and deleted immediately in `defer` after each turn.
3. **Zero Orphan Processes**: Both clients track spawned PIDs, send `SIGTERM` -> wait `400ms` -> `SIGKILL` on stop/error/`applicationShouldTerminate`/`applicationWillTerminate`.
4. **Companion XSS Safety**: All dynamic streaming answers, Screen Insight cards, and Slide Timeline chips render strictly via DOM APIs / `textContent`. No raw `innerHTML`.
5. **Privacy Badges**: `pi` models on `opencode-go` or non-local `deepseek` routes are clearly badged `non-ZDR`. All models are allowed by default (`piStrictPrivacyBlockNonZDR = false`) with an opt-in switch that blocks exactly these routes. It does not check how long other providers keep data, and its label says so.

## 4. `VisualChangeGate` State Machine & Perception Pipeline

- Per-frame Apple Neural Engine pipeline (`VisionFeatureExtractor`):
  - `VNGenerateImageFeaturePrintRequest` for visual distance.
  - `VNRecognizeTextRequest(.fast)` for OCR token Jaccard delta & dense technical content detection (code punctuation / tables / line count >= 18 -> `.high` LOD).
- State transitions:
  - `off` -> `watching` -> `changing` (visual distance >= `0.28` or OCR delta >= `0.22`) -> `settling` (frame-to-frame stabilizes: visual < `0.14` and OCR < `0.08`, dwell >= `1.2s`) -> `analyzing` -> `cooldown` (`20s`) / `budgetCapped` (rolling 60s window >= `maxAnalysesPerMinute`, default `3`).
  - `pausedHidden` when overlay is hidden (`⌃⌥M`) and `autoPauseWhenHidden == true`.
  - Changing auto-pause while visible preserves the current status, including a capture error. A superseded start cannot report an error on the replacement stream.
  - Retain the latest dirty frame during inference and reconsider it at the next free heartbeat. Reset pending work when the target changes, preserving the budget.
  - Slide OCR SHA-256 deduplication against the last 5 analyzed slides suppresses immediate flick-backs.
- Adaptive JPEG LOD: `.low` (`1024px`, quality `0.72`) for general slides; `.high` (`1600px`, quality `0.84`) for dense code/tables/low OCR confidence.

## 5. Verification Plan

- Backward-compatible `Settings.init(from:)` decoding (`{}` and `v2.3.0` JSON).
- Fake stdio JSON-RPC contract tests for `CodexAppServerClient` and `PiRPCClient` (fragmentation, interleaved events, approval denial, `non-ZDR` gate, vision mismatch failover, error surfacing, cancellation, crash respawn, zero orphan PIDs).
- Deterministic 15-frame `CGContext` + real Apple `Vision` replay test for `VisualChangeGate`.
- Live opt-in CLI probes against real `codex app-server` and `pi --mode rpc`.
- Adversarial `interrogate` review + `improve` + two-axis `code-review`.
- Real `agent-browser` E2E at Desktop (`1280x800`) and Mobile (`390x844`).
- Signed Release `.app` build (`v2.4.0`, build `16`) and launch/SIGTERM smoke.
