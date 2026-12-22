# Security and privacy for Meeting Me

## Reporting a problem

The [fork maintainer](https://github.com/mneves75) handles reports for the latest stable release of [mneves75/Meeting-Me](https://github.com/mneves75/Meeting-Me). Contact the maintainer privately if you already have a channel. Otherwise, request a private channel in a comment on the affected release commit. Include only the macOS version and Meeting Me version in that request. Never post sensitive details, credentials, meeting data or example captures publicly.

Once a private channel is confirmed, send a minimal reproduction using synthetic data, the expected behavior, the observed behavior and the affected version. The maintainer should reproduce it with disposable data, assess impact, coordinate a fix and publish release notes after affected users can update.

## What leaves the Mac

- Floating Chat sends the question, up to 4 current pasted or manually captured images (JPEG up to 1,600 px), up to ten recent completed exchanges within 48,000 UTF-8 bytes, and only explicitly selected context to the selected provider (default Codex App Server · `gpt-6.3-astra` · `medium`; any enabled route in Settings → Models). Context attachments — a manual region/window capture, one indexed local RAG project, or recent transcript excerpts (at most 24 lines / 8,000 characters) — are off by default, visible as badges and reset after a successful send. Chat RAG is limited to Local GGUF embeddings served by the built-in loopback llama-server and built-in reranking; online embeddings and arbitrary Ollama endpoints are rejected, and transcript consent is bound to the meeting UUID. The conversation stays in memory; Codex uses temporary `0600` JPEG files removed when the turn ends. Clearing the local conversation or cancelling cannot retract requests already sent. Provider retention is independent. Closing chat leaves a recording active, and the floating panel may be visible in screen shares. See the [privacy checks for v2.7.0](docs/CHAT_PRIVACY_AUDIT.md).
- Separate meeting features may transmit audio, transcripts, screen content or document excerpts to selected providers. Check their retention policies before sharing sensitive material. The chat panel may be visible in screen shares.
- Questions sent through Codex go to an isolated thread with no tools, connected servers, hooks or personal instructions. The app sends the question only after Codex confirms that. Versions 2.4.0 to 2.7.1 did not do this: update if you use Codex. Pi runs with its tools, extensions and servers turned off.
- Remote Companion is optional and off by default. The default listener is loopback. LAN mode uses HTTP without transport encryption. Keep it off on shared or untrusted networks. Anyone with a valid pairing token can access the session.
- Store downloads only from the [fork releases](https://github.com/mneves75/Meeting-Me/releases). Compare the ZIP with the published SHA-256 and check the Developer ID signature. Keep macOS security checks enabled.

## Lost device or exposed credential

1. Disable Companion, close the application on affected devices and revoke provider sessions and affected keys from a trusted device. Restarting Companion invalidates its old pairing token.
2. Review provider usage, billing and sign-in history. For a maintainer device, revoke affected repository access and signing credentials and inspect release assets and workflow runs before resuming distribution.
3. Restore access with replacement credentials only after securing the device. Keep disk encryption and automatic screen locking enabled. Record the incident and affected versions without copying meeting content or secrets.
