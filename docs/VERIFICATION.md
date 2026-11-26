# Verification record and remaining work

## Checked

- Release macOS `.app` builds and ad-hoc signature succeeds. Intel build selected
  automatically for the installed Intel-only VLC; application runs on Apple
  Silicon through Rosetta. The app and libraries also compile for arm64.
- Eleven XCTest tests pass, including real loopback HTTP tests: feed parsing,
  missing metadata, malicious markup/URLs, DTD/encoding rejection, nesting/size
  limits, query escaping, backend auth separation, multipart upload, actual
  TorrServer file IDs, add/get/status flow, redirects and safe error handling.
- Actual libVLC **3.0.16** playback smoke passes using the existing installation:
  authenticated loopback HTTP, H.264/Matroska, NSView embedding, advancing time,
  pause/resume, seeking, decoded PNG snapshot. Snapshot inspected; generated test
  pattern at the post-seek timestamp. No audio track and audio output disabled.
- App launched in disconnected demo mode. An app-content-only render was inspected
  for layout and missing-metadata copy. Native glass/button layers do not capture
  faithfully with `cacheDisplay`; a complete compositor screenshot was unavailable.
  This is **not** a full manual UI/accessibility acceptance test.
- Official upstream API and license references checked; see API.md and
  THIRD_PARTY.md. No third-party runtime, binary clip or screenshot is published.

## Not established

- No real Jackett credentials or live TorrServer were used. The complete live
  search → swarm metadata → stream pipeline remains untested. The fixture server
  tests the HTTP contract but is not a real BitTorrent implementation.
- Keychain read/save code compiles; no user Keychain entry was created during
  testing. Manual settings, original-page links and image-loading UI need a user
  acceptance pass with their own services.
- arm64 libVLC playback is untested because the available VLC installation was
  Intel-only. The minimum macOS 13 deployment target is not an OS-matrix test.
- A generated fast-start MP4 did **not** complete the initial playback check with
  the old installed VLC 3.0.16: playback ended prematurely after about 250 ms.
  H.264 in Matroska passed. This does not establish whether the MP4 issue is in
  that old VLC's demux/prefetch path or the synthetic HTTP fixture. No universal
  codec/container success is claimed; use an up-to-date VLC 3.x and verify your
  media/server combination. No large downloads or live playback tests were used
  to work around this finding.

## UI choices

Host: one native desktop window, minimum 1,000 × 760 points. The user asks
“which release is this?” and “can I play its video here?” A left-hand result list
makes seed counts/sizes comparable; release details and the embedded video share
the right-hand pane. Missing feed evidence is stated beside the corresponding
field. Backend activity is ambient in the fixed-height footer; settings and image
network access are on demand. Native controls, no decorative dashboards.
