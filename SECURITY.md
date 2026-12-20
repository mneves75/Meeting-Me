# Security and privacy for Meeting Me

## Reporting a problem

The [fork maintainer](https://github.com/mneves75) handles reports for the latest stable release of [mneves75/Meeting-Me](https://github.com/mneves75/Meeting-Me). Contact the maintainer privately if you already have a channel. Otherwise, request a private channel in a comment on the affected release commit. Include only the macOS version and Meeting Me version in that request. Never post sensitive details, credentials, meeting data or example captures publicly.

Once a private channel is confirmed, send a minimal reproduction using synthetic data, the expected behavior, the observed behavior and the affected version. The maintainer should reproduce it with disposable data, assess impact, coordinate a fix and publish release notes after affected users can update.

## What leaves the Mac

- Floating Chat sends the question, the current image if present and up to ten recent completed exchanges within 48,000 UTF-8 bytes to the configured Codex account. It keeps the conversation in memory and uses a temporary JPEG for the current attachment. Clearing the local conversation cannot retract requests already sent. Provider retention is independent. Closing chat leaves a recording active. See the [privacy checks for v2.6.1](docs/CHAT_PRIVACY_AUDIT.md).
- Separate meeting features may transmit audio, transcripts, screen content or document excerpts to selected providers. Check their retention policies before sharing sensitive material. The chat panel may be visible in screen shares.
- Remote Companion is optional and off by default. The default listener is loopback. LAN mode uses HTTP without transport encryption. Keep it off on shared or untrusted networks. Anyone with a valid pairing token can access the session.
- Store downloads only from the [fork releases](https://github.com/mneves75/Meeting-Me/releases). Compare the ZIP with the published SHA-256 and check the Developer ID signature. Keep macOS security checks enabled.

## Lost device or exposed credential

1. Disable Companion, close the application on affected devices and revoke provider sessions and affected keys from a trusted device. Restarting Companion invalidates its old pairing token.
2. Review provider usage, billing and sign-in history. For a maintainer device, revoke affected repository access and signing credentials and inspect release assets and workflow runs before resuming distribution.
3. Restore access with replacement credentials only after securing the device. Keep disk encryption and automatic screen locking enabled. Record the incident and affected versions without copying meeting content or secrets.
