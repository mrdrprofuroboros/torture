# Torture

A small macOS app for searching your own Torznab endpoint and watching a selected
video through your own TorrServer. Video stays **inside the app**, decoded by
real libVLC. No playlists, VLC handoff, embedded browser, or local BitTorrent engine.

**MVP, source distribution.** It is not a replacement for setting up Jackett and
TorrServer, and it does not provide trackers, accounts, or content. Use only media
you are authorized to access.

## Requirements

- macOS 13 or newer; Xcode / Swift 5.9 or newer to build.
- A current **VLC 3.x** installation from [VideoLAN](https://www.videolan.org/vlc/).
  VLC 4 is not supported. Prefer a VLC build native to your Mac's architecture.
- Your own Jackett/Torznab API endpoint and API key.
- Your own TorrServer with the Matrix HTTP API (`/torrents`, `/torrent/upload`,
  `/stream`). Optional HTTP Basic authentication is supported.
- Python 3 for tests; FFmpeg only for the optional local playback smoke test.

## Build and run

```sh
git clone https://github.com/mrdrprofuroboros/torture.git
cd torture
./scripts/build.sh
open .build/Torture.app
```

The script builds a release `.app` and signs it locally with an ad-hoc signature.
It does not install anything or modify VLC. You can copy the built app to your
Applications folder yourself. This is not a notarized release or an App Store app.

If VLC is elsewhere:

```sh
VLC_APP='/path/to/VLC.app' ./scripts/build.sh
```

Set that same path in the app's Settings. The build script matches the installed
libVLC architecture. An Intel-only VLC on Apple Silicon produces an Intel Torture
build requiring Rosetta; installing native VLC and rebuilding is preferable.
Restart Torture after changing VLC installations (plugins remain loaded for the
process lifetime). Do not mix libraries/plugins from different VLC installations.

## Connect your backends

In **Settings**:

1. Paste the full Torznab API endpoint, including its API path. For Jackett this is
   usually `http://localhost:9117/api/v2.0/indexers/YOUR_INDEXER/results/torznab/api`.
   Use your own host/indexer; remove any query string such as `?apikey=…`.
2. Put the API key in its separate secure field.
3. Set the TorrServer base URL, for example `http://localhost:8090`, and optional
   Basic username/password. Reverse-proxy path prefixes are supported.
4. Set the installed VLC.app path and **Save to Keychain**.

New installs start with `http://127.0.0.1:9117/api/v2.0/indexers/all/results/torznab/api`
for Jackett and `http://127.0.0.1:8090` for TorrServer. No server is installed or
started by this app. Supply your own Jackett API key; tracker logins are configured
in Jackett, not Torture. Use HTTPS for remote backends,
or a trusted local/VPN network: HTTP exposes API keys, credentials and traffic.
Use trusted servers; TorrServer receives your selected magnet or torrent metadata
and will contact peers. This app makes no anonymity promise. Allow macOS local
network access if prompted for a LAN backend.

Search → select a release → **Watch**. The largest playable video starts right
there, muted. No file picker or second Play button. **Open magnet…** uses the same
flow. Watching starts peer activity on TorrServer; only watch authorized content.

The compact media bar has pause/resume, stop, mute and volume, elapsed time and
seek, audio tracks, subtitles including Off, a PNG snapshot and video fullscreen.
Volume changes do not unmute. With video focused: Space pauses, arrows seek ten
seconds, M toggles mute, F toggles fullscreen, and Escape leaves fullscreen.
Double-click video or use Control-Command-F for native fullscreen. The sidebar
and release details disappear without moving the live VLC view to another host.

**Unsaved, not forcibly deleted.** Watch sends `save_to_db: false` and never adds
a multipart `save` field. Stop, natural end, replacement and orderly quit release
the media player and HTTP reader. TorrServer controls cache expiry and seeding;
Torture does not guarantee immediate removal or deletion after a crash/outage.

MatriX.150 has no atomic create-owner token or conditional drop. A preflight list
includes active and saved entries, but absence cannot prove exclusive ownership:
another viewer can start between requests. Consequently Torture never sends
`drop`, `rem` or `wipe`. Existing entries, failed/malformed lists, lost add responses
and cancelled metadata requests all leave server retention alone. This protects
other viewers and saved torrents. See [the checked contract](docs/API.md).

## What the feed supplies—and what it doesn't

The detail pane shows title, indexer, date, size, seeders, peers, supported release
attributes, description, original release link and comments/details link.
Missing data is explicitly marked unknown or unavailable. Description markup is
converted to plain text; it is never rendered as HTML.

Poster URLs (`coverurl`), Media RSS images and quoted `<img src>` URLs from the
feed description are supported. **Load feed images** is opt-in, because it contacts
those hosts directly. Image requests carry no backend credentials or browser
cookies. There is no metadata enrichment, login scraping, captcha automation,
or fetching of the original page inside the app. Original-page links open in
your normal browser on request. If the feed provides no link, none is invented.

## Privacy and boundaries

- Settings—including URLs and passwords—are stored only in the macOS Keychain
  under service `org.torture.desktop`, account `backends`; not in the repository,
  preferences, analytics, or log dumps. To forget them, delete that item in
  Keychain Access. Rebuilt ad-hoc signatures may cause Keychain to ask again.
- API networking uses ephemeral URLSession storage, no cookies or disk cache,
  response-size limits, and no automatic redirects. API error bodies are not
  displayed. Search results live only in memory.
- Prefer feed magnets. Otherwise the client fetches the `.torrent`, then uploads
  its bytes to TorrServer: the Jackett download URL/API key is **not** forwarded
  to that backend. Torrent metadata can itself contain private tracker passkeys;
  only use a TorrServer you trust with those.
- Torrent downloads follow same-origin HTTP redirects or a magnet redirect only.
  Cross-origin redirects fail explicitly; use a feed magnet or the original page.
  This deliberately excludes some providers rather than forwarding credentials.
- libVLC connects directly to TorrServer's HTTP stream. Basic credentials are
  attached to the in-memory stream URL, never stored as a playlist or logged by
  the app. VLC runs quiet, ignores its normal config, disables network metadata,
  and uses an in-memory keystore. Trust the server not to redirect that stream.
- The app is not sandboxed. Keep VLC and your backends updated. No software can
  promise that an OS crash report or another process inspecting memory will never
  contain in-memory data.

## Tests

```sh
./scripts/test.sh             # hermetic parser/request + real loopback HTTP tests
./scripts/playback-smoke.sh   # optional; installed VLC + FFmpeg, no external traffic
./scripts/ui-smoke.sh         # release app, offscreen fixture Watch/resize/lifecycle tests
```

The playback test generates twenty seconds of H.264 in Matroska with two digital-
silence audio tracks and one synthetic subtitle. Loopback serves fixture-only
Basic authentication and byte ranges. Tests check advancing time, pause/resume,
seek, decoded-frame PNG, track selection/Off and centered OpenGL viewports at
three sizes. Test output uses `--no-audio` and `--aout=dummy`, even when selecting
an audio track. Nothing is played through speakers.

The UI test uses the release app in an offscreen window, with injected fixture
configuration and no Keychain access. It exercises Search → Watch autoplay,
keyboard transport/mute, video-first layout and restoration without reparenting,
centered aspect-fit inside SwiftUI, Stop/replacement/end/quit and cancellation
during add/metadata. It does not enter native fullscreen Spaces or automate the
user's app. Generated files stay under ignored `.build/smoke/`. App-only bitmap
renders omit GPU video and some native control layers; they are not compositor
screenshots. No test joins a swarm or accesses a real indexer. `swift test` alone
skips HTTP integration tests unless the fixture server is set up.

For a disconnected UI demonstration (does not read Keychain or contact backends):

```sh
.build/Torture.app/Contents/MacOS/Torture --demo
```

See [verification and limits](docs/VERIFICATION.md) for what was actually checked,
and [upstream API references](docs/API.md) for the wire contract.

## MVP limits

- First result page only (requests up to 100 per tracker); no pagination. On Jackett’s `all` endpoint, results appear as each tracker replies. You can Watch a result immediately; this stops the rest of the search.
- TorrServer v1 infohash response required. Metadata polling is bounded to 60 seconds;
  a slow/unseeded torrent can time out. No automatic retry loops.
- Videos are identified by common filename extensions. Archives, ISO/disc navigation,
  external subtitle files, episode picking and resume history are not implemented.
- Codec/container support depends on the installed VLC and server. Seeking into
  uncached torrent regions can buffer. No live swarm integration was tested here.
- XML is UTF-8 only, capped at 8 MiB, depth 64 and 1,000 items; torrent downloads at 8 MiB;
  images at 5 MiB, 8,192 pixels per axis and 12 images per release. Feed HTML
  extraction is intentionally limited, not a full rich-text reader.
- Requires backend HTTP auth, not browser-session logins or interactive SSO.

## License

Original code and synthetic fixtures: [MIT](LICENSE). libVLC is user-installed,
not bundled. Read [THIRD_PARTY.md](THIRD_PARTY.md) before redistributing any VLC
libraries, plugins or binary package: LGPL/GPL obligations still apply to those
components.
