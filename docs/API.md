# Upstream contracts checked

The MVP was checked against official source, not third-party API examples.
Revisions below identify the exact source examined; runtime compatibility still
requires testing your deployed backend version.

## Jackett / Torznab

Jackett revision `d8f6802599bfbf8aa3409df81f4d8d68f7fab685`:

- [README: Torznab query syntax](https://github.com/Jackett/Jackett/blob/d8f6802599bfbf8aa3409df81f4d8d68f7fab685/README.md#jackett-torznab-query-syntax)
- [ResultPage.cs: actual RSS serialization](https://github.com/Jackett/Jackett/blob/d8f6802599bfbf8aa3409df81f4d8d68f7fab685/src/Jackett.Common/Models/ResultPage.cs)
- [Torznab draft specification](https://torznab.github.io/spec-1.3-draft/index.html)

Search is GET on the supplied full endpoint with `t=search`, `q`, `apikey`,
`limit=100`. `enclosure`/`link` carry the download or magnet, `comments` carries
release details, `guid` can identify the original release. `torznab:attr` carries
`seeders`, `peers`, `coverurl`, `magneturl`, categories and other metadata.
Jackett does not guarantee a rich description or screenshots.
For Jackett's `all` path, `t=indexers&configured=true` discovers same-origin individual
feeds. The app searches up to six at a time and displays each response as it arrives.
An individual search can fail or time out without discarding other results.

## TorrServer

YouROK/TorrServer **MatriX.150**, annotated tag `31924cec3e8609e18c99c4f354363ea6c1a8109a`,
commit `0c48c9ac78de2864f5fc9341e8caf89d355a4850`:

- [Routes](https://github.com/YouROK/TorrServer/blob/0c48c9ac78de2864f5fc9341e8caf89d355a4850/server/web/api/route.go)
- [Torrent add/get JSON](https://github.com/YouROK/TorrServer/blob/0c48c9ac78de2864f5fc9341e8caf89d355a4850/server/web/api/torrents.go)
- [Multipart upload](https://github.com/YouROK/TorrServer/blob/0c48c9ac78de2864f5fc9341e8caf89d355a4850/server/web/api/upload.go)
- [Stream query semantics](https://github.com/YouROK/TorrServer/blob/0c48c9ac78de2864f5fc9341e8caf89d355a4850/server/web/api/stream.go)
- [Status response types](https://github.com/YouROK/TorrServer/blob/0c48c9ac78de2864f5fc9341e8caf89d355a4850/server/torr/state/state.go)
- [Status file ordering / one-based IDs](https://github.com/YouROK/TorrServer/blob/0c48c9ac78de2864f5fc9341e8caf89d355a4850/server/torr/torrent.go)

The client uses:

0. Best-effort `POST /torrents`, JSON `{action: "list"}`, with a three-second
   request timeout. Reject malformed/partial lists rather than treating them as empty.
1. `POST /torrents`, JSON `{action: "add", link: MAGNET, title: TITLE,
   save_to_db: false}`, or `POST /torrent/upload` with one multipart `file`.
   The latter returns one status object, not an array, for one successful upload.
2. `POST /torrents`, JSON `{action: "get", hash: HASH}`, until `file_stats` arrives.
3. Direct HTTP media `GET /stream?link=HASH&index=FILE_ID&play=` from libVLC.

The file `id` is supplied by the server (one-based, sorted by server path rules),
not the Swift list position. No `/m3u`, `m3u` query, or external player is used.
Basic auth is optional. Upload omits the `save` field entirely: upstream tests
its **presence**, not whether its text says `false`.

### Retention and ownership

Checked [`apihelper.go`](https://github.com/YouROK/TorrServer/blob/0c48c9ac78de2864f5fc9341e8caf89d355a4850/server/torr/apihelper.go)
and [`torrent.go`](https://github.com/YouROK/TorrServer/blob/0c48c9ac78de2864f5fc9341e8caf89d355a4850/server/torr/torrent.go):

- `ListTorrent` merges the live map with saved database entries.
- `DropTorrent` removes/closes the live torrent, not its database record. It can
  disrupt another viewer. `RemTorrent` also deletes database records and, with
  disk storage enabled, cache files. `wipe` calls removal for every listed entry.
- `AddTorrent` can reuse an existing torrent and returns no created/owner token.
  Neither add nor drop supports an ownership lease or atomic compare-and-drop.
  A title/data marker or a reader-count check cannot close that race.
- `CloseReader` extends the configured disconnect timeout. `expired()` checks
  for zero readers and the expiry time. Expiry is server policy, not a promise of
  immediate disk deletion. Pending metadata and outages may delay cleanup.

Torture records new-unowned, pre-existing or unknown status for honest UI copy.
**None grants permission to drop.** There is no destructive cleanup callback to
lose if add succeeds but its response is cancelled. All client exit paths stop
and release the media player; normal server expiry remains responsible for
unsaved entries. No live server mutation was used to verify this contract.

## libVLC

VideoLAN's current stable major API is 3; checked branch revision
`b840693ed881a5594b5c0d657fde5e979a2b8c20`:

- [Official embedding overview and license](https://www.videolan.org/vlc/libvlc.html)
- [Media player C API, including NSView embedding](https://github.com/videolan/vlc/blob/b840693ed881a5594b5c0d657fde5e979a2b8c20/include/vlc/libvlc_media_player.h)
- [Media creation API](https://github.com/videolan/vlc/blob/b840693ed881a5594b5c0d657fde5e979a2b8c20/include/vlc/libvlc_media.h)
- [HTTP access credential handling](https://github.com/videolan/vlc/blob/b840693ed881a5594b5c0d657fde5e979a2b8c20/modules/access/http/access.c)

`dlopen`/`dlsym` bind the installed library's stable C ABI. The sibling
`libvlccore.dylib` is loaded first to resolve VLC.app's `@rpath` install name;
`VLC_PLUGIN_PATH` points at the same installation. No dylib is copied or patched.
The drawable is a retained NSView passed to `libvlc_media_player_set_nsobject`.
HTTP Basic credentials use libVLC's URL credential mechanism, not invented
`http-user`/`http-pwd` options. The smoke test exercises that authentication path.


The media bar binds the libVLC 3 volume, audio-track and SPU description/selection
APIs, including track ID `-1` for Off. Lists are copied and freed using
`libvlc_track_description_list_release`; a small C ABI declaration lets the
compiler lay out the linked list instead of assuming Swift struct offsets.
Snapshot uses `libvlc_video_take_snapshot`. Autoscale `0`, default aspect and no
crop preserve the source aspect. Native AppKit fullscreen keeps one drawable
inside its original SwiftUI host.

One libVLC runtime stays loaded for process lifetime; each Watch gets a player
that is released on stop/end/replacement. VLC's macOS outputs enqueue layer/view
cleanup on the main queue, including nested work and autoreleases. Releasing the
last libVLC instance immediately can unload the plugin while those blocks still
exist. A loopback UI regression reproduced that crash; retaining one runtime
fixed it without retaining media, active readers or stopped video outputs.
