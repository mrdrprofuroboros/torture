# Verification record and remaining work

## Checked

- Release macOS `.app` builds and ad-hoc signature succeeds. Intel build selected
  automatically for the installed Intel-only VLC; application runs on Apple
  Silicon through Rosetta. The app and libraries also compile for arm64.
- Seventeen XCTest tests pass on arm64 and on x86_64 through Rosetta, including real loopback HTTP: existing feed/search,
  security and request coverage plus new/existing torrents, malformed/unavailable
  preflight lists, add failure and cancellation. Fixtures reject and audit every
  mutation; only list/add/get and unsaved multipart upload are accepted.
- Actual libVLC **3.0.16** release smoke passes with the existing Intel installation:
  authenticated loopback H.264/Matroska, advancing time, pause/resume, seek and a
  decoded PNG snapshot. The generated frame was inspected. Two digital-silence
  audio tracks and a subtitle can be selected, including Off. Output is disabled
  with `--no-audio` plus `--aout=dummy`; no sound is emitted.
- The release app's offscreen fixture mode exercises real Search → Watch autoplay,
  using only the largest video's server ID. It checks keyboard pause/mute, seek,
  Stop, live replacement, natural end, orderly shutdown and cancellation during
  add/metadata. Every exit releases the player and removes its native output.
- Three repeated release smoke runs pass. Settled GL viewports inside the SwiftUI detail pane pass centered aspect-fit
  checks at compact, video-first and restored sizes. The same live drawable and
  output remain in the same host, and the sidebar collapses to zero width.
  The standalone player also passes three wide/tall aspect-fit viewport checks.
- App-content bitmap renders were inspected for toolbar density and layout.
  Native glass/button layers and GPU video do not capture faithfully with
  `cacheDisplay`; these are not compositor screenshots. The original evidence
  was the user's description of an off-center/cropped image with black only at
  the right, text controls and missing fullscreen/track menus. No desktop capture
  or automation of the user's running app was used.
- Official upstream API and license references checked; see API.md and
  THIRD_PARTY.md. No third-party runtime, binary clip or screenshot is published.

## Not established

- Native fullscreen Space entry/exit, Escape routing during its animation,
  save-panel interaction and a full VoiceOver pass remain manual acceptance
  checks. Video-first layout and stable live hosting were tested offscreen, not
  the system fullscreen transition itself.
- No immediate deletion is promised. MatriX.150 has no atomic ownership or
  compare-and-drop API, so Torture never drops/removes shared entries. Client
  release is tested; expiry timing/disk removal on a live server, after a crash,
  or during an outage is not established. See API.md for the source-checked policy.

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


The media toolbar stays below the video, with timeline and transport always visible.
Audio/subtitle choices and the snapshot save dialog are on demand. Watch replaces
Prepare, the file dropdown and the second Play gate. The largest playable file is
the only default; this is not an episode browser. Fullscreen is video-first within
the same native window, not a second live host for the VLC drawable.


On this toolchain, `swift test --triple x86_64-apple-macosx13.0 -c release`
built the Intel bundle but launched an arm64 test helper. The same release XCTest
bundle passed all 17 tests when run with `arch -x86_64 xctest` and the loopback
fixture server. This is a runner-architecture limitation, not an ignored test failure.
