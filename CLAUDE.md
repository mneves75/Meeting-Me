@AGENTS.md

For Floating Chat (v2.9.1), see `ChatTests` and the Floating Chat section of `AGENTS.md`. Keep pasted content separate from meeting storage. Context attachments (region/window capture, local RAG project, recent transcript excerpts) are explicit per-message opt-ins with visible badges and reset after success. Follow [the privacy regression checks](docs/CHAT_PRIVACY_AUDIT.md) for recording, undo, cancellation and context isolation.

For screen research, read [the research specification](docs/SCREEN_RESEARCH_SPEC.md) and [privacy boundaries](SECURITY.md). Verify captures with synthetic frames, test approval again after an endpoint change and run the release app check in AGENTS.md.

For interface text, follow the five-language `tr` convention in `AGENTS.md`. Keep the interface language independent of the AI reply language.

Use `./init.sh` for tests/models/lint/windows/benchmark/build/clean and consult `docs/PRESENTATION_MODE_SPEC.md`, `docs/LIVE_SCREEN_CLI_SPEC.md`, and `docs/HILLCLIMB_V28_REPORT.md` before changing presentation stealth, concept watch, companion, CLI runtime, state machines, or screen watch behavior.
