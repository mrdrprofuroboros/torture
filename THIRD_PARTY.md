# External software and redistribution

Torture's original source and synthetic test fixtures are MIT licensed.
This repository and its generated `.app` do **not** contain VLC, libVLC,
VLCKit, codecs, plugins, Jackett, TorrServer, or third-party media.

## libVLC / VLC

Install VLC separately from [VideoLAN](https://www.videolan.org/vlc/).
Torture loads the stable libVLC 3 C interface and plugins from that installation
at runtime; it never launches the VLC executable. Its native NSView is passed to
`libvlc_media_player_set_nsobject`.

[libVLC is LGPL 2.1](https://www.videolan.org/vlc/libvlc.html).
The full VLC application and individual plugins/dependencies can have **different
licenses, including GPL**. Do not assume that every file inside VLC.app is LGPL.
See [VideoLAN's legal guidance](https://www.videolan.org/legal.html), the
[upstream COPYING.LIB](https://github.com/videolan/vlc/blob/3.0.x/COPYING.LIB),
[complete source tree](https://code.videolan.org/videolan/vlc), and
[release source archives](https://download.videolan.org/pub/videolan/vlc/).

The default route is deliberately source-only distribution of Torture, plus a
user-installed VLC distribution with its own notices. The installation path is
configurable, the library remains replaceable, and this project imposes no
restriction on modifying it or reverse engineering to debug those modifications.
There is no hardened-runtime library validation or static linkage.

If you redistribute VLC libraries/plugins with a Torture binary, **that is a
new packaging decision**. Include the applicable licenses and notices, meet
corresponding-source and relinking/replacement obligations under the actual
LGPL/GPL versions, and audit every bundled codec/dependency. An upstream link
alone is not a substitute for the applicable source-distribution obligations.
Do not publish a bundled build on the assumption that this source-only project's
MIT license covers those components.

## Other tools

Jackett and TorrServer are independently installed, user-operated HTTP backends;
neither is copied or embedded. Python's standard library supplies the loopback
test server. An independently installed FFmpeg generates a short silent test
pattern for the optional playback test. No FFmpeg binary or encoded fixture is
redistributed. No logos, artwork, tracker lists, or third-party film clips are
included.
