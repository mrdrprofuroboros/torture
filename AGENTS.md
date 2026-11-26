# Torture

Keep this a small native macOS HTTP client. No local BitTorrent engine, tracker
lists, automatic login/captcha work, analytics, external-player handoff, or web
view for feed HTML. Use only AGENTS.md for agent instructions.

- SwiftPM, AppKit/SwiftUI, Foundation and Security; libVLC is loaded from the user's
  own installation, never vendored. Review THIRD_PARTY.md before packaging changes.
- Treat feeds/URLs/media as untrusted. Secrets belong only in Keychain and memory.
  Never print requests, raw server errors, stream credentials, or personal paths.
- Keep API facts grounded in docs/API.md and current upstream implementation.
- `./scripts/test.sh` runs unit and loopback integration tests.
- `./scripts/playback-smoke.sh` generates its own silent clip and disables audio
  output in libVLC. Never test with sound or real swarms without explicit approval.
- `.research/` and `.build/` are private scratch space, not publication inputs.
  Review staged files for secrets, household data, home paths and binaries before
  pushing. Publish only source, licenses, docs and synthetic fixtures.
