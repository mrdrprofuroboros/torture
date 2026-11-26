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

YouROK/TorrServer revision `227de0c1ec16d038d098b49232c41e34ce3d626e`:

- [Routes](https://github.com/YouROK/TorrServer/blob/227de0c1ec16d038d098b49232c41e34ce3d626e/server/web/api/route.go)
- [Torrent add/get JSON](https://github.com/YouROK/TorrServer/blob/227de0c1ec16d038d098b49232c41e34ce3d626e/server/web/api/torrents.go)
- [Multipart upload](https://github.com/YouROK/TorrServer/blob/227de0c1ec16d038d098b49232c41e34ce3d626e/server/web/api/upload.go)
- [Stream query semantics](https://github.com/YouROK/TorrServer/blob/227de0c1ec16d038d098b49232c41e34ce3d626e/server/web/api/stream.go)
- [Status response types](https://github.com/YouROK/TorrServer/blob/227de0c1ec16d038d098b49232c41e34ce3d626e/server/torr/state/state.go)
- [Status file ordering / one-based IDs](https://github.com/YouROK/TorrServer/blob/227de0c1ec16d038d098b49232c41e34ce3d626e/server/torr/torrent.go)

The client uses:

1. `POST /torrents`, JSON `{action: "add", link: MAGNET, title: TITLE,
   save_to_db: false}`, or `POST /torrent/upload` with one multipart `file`.
   The latter returns one status object, not an array, for one successful upload.
2. `POST /torrents`, JSON `{action: "get", hash: HASH}`, until `file_stats` arrives.
3. Direct HTTP media `GET /stream?link=HASH&index=FILE_ID&play=` from libVLC.

The file `id` is supplied by the server (one-based, sorted by server path rules),
not the Swift list position. No `/m3u`, `m3u` query, or external player is used.
Basic auth is optional. Upload omits the `save` field entirely: upstream tests
its **presence**, not whether its text says `false`.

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
