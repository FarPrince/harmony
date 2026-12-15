# Harmony on Qt Quick (Rust + QML)

Harmony since 2.0.0: its UI on Qt Quick, the toolkit KDE Plasma itself is built on, with the app logic in Rust
([cxx-qt](https://github.com/KDAB/cxx-qt) bridges the two). It replaced the Flutter app (in the history up to `v1.2.0`),
keeping its Material 3 Expressive look and features, and reads and writes the same files (`~/.local/share/harmony`:
`library.json`, `config.json`, `covers/`, `artists/` and the ListenBrainz caches), so an upgrade keeps the library, the queue,
the settings and the Last.fm sign-in, which is used for scrobbling only (sign in to ListenBrainz in Settings for charts and history).

The point of the port is drawing cost. Flutter redraws the whole window for every frame. Qt Quick keeps a retained
scene graph: an unchanged frame costs nothing, and a moving wave only moves an already uploaded layer.

## Build and run

Needs Rust (1.85 or newer), Qt 6.4 or newer (Quick, Quick Controls, Quick Shapes, Shader Tools for `qsb`) and libmpv.

```bash
# Fedora
sudo dnf install qt6-qtdeclarative-devel qt6-qtbase-private-devel qt6-qtshadertools-devel mpv-devel rust cargo
# Debian / Ubuntu
sudo apt install qt6-declarative-dev qt6-shadertools-dev qml6-module-qtquick-shapes qml6-module-qtquick-controls \
  qml6-module-qtquick-dialogs qml6-module-qtquick-layouts libmpv-dev cargo

cd kde
QMAKE=$(command -v qmake6 || echo /usr/lib/qt6/bin/qmake) cargo build --release
./target/release/harmony-kde            # --size 1920x1080 sets the window size
```

`HARMONY_DATA` points it at another data folder. If `qsb` is not at `/usr/lib/qt6/bin/qsb`,
set `QSB`. On Fedora, Qt sends the app's messages to the journal when stderr is not a terminal;
`QT_FORCE_STDERR_LOGGING=1` keeps them on stderr.

`scripts/install.sh` installs the release build for the current user, without root: `~/.local/bin/harmony-kde` and
"Harmony (Qt)" in the application launcher, under the app id `harmony.rust`. `scripts/install.sh --remove` takes it
away again and keeps the library data. `scripts/build-rpm.sh` builds the RPM instead (`packaging/harmony.spec`).

`cargo test --release` runs the unit tests of the core (queue, synced lyrics, artist splitting and pictures, formatting,
Audio info, the ListenBrainz API, the charts and the insights).

## Layout

```
src/core/     library (lofty tags, covers, scanning), lyrics and their matching, queue, player (libmpv),
              Material colors (material-colors), MPRIS / accent portal / inhibit (zbus), artist pictures,
              ListenBrainz (the API, the charts, the insights and the details), Last.fm scrobbling and the local
              scrobble log
src/app.rs    the app's state and behavior, apart from Qt (src/app/: the charts, ListenBrainz and scrobbling)
src/bridge.rs the Backend singleton and the list models QML sees
qml/          Theme, Nav (pages, history, selection, the slow and frame clocks), the shell, pages, Now playing, panels
shaders/      the rounded cover corners, the frosty background and the lyrics / queue edge fade (compiled to .qsb at
              build time; the .qsb files are committed too)
packaging/    the RPM spec and the desktop entry
scripts/      install.sh, build-rpm.sh, gpu-sample.sh and hidden-session.sh for measuring (see LOCAL-TEST.md), and
              fake-listenbrainz.py, a stand-in server with made-up data (`HARMONY_LISTENBRAINZ=http://127.0.0.1:8765/1/`; `HARMONY_LASTFM` does the same for Last.fm's address)
```

## What is ported

Everything the Flutter app does:

- Library: tracks (sortable columns), albums, artists, genres, recently added, recently played and most played, live
  search with artists, albums and tracks, album / artist / genre pages, scanning, refresh and reindex, refresh on
  launch, visible tabs, statistics. Artist pictures: a local `artist.jpg` first, then Deezer, cached as Flutter's.
- Selecting several (Ctrl+click, Shift+click, the check box on tiles), the selection bar and menu.
- Queue: play next, add, remove, drag to reorder, clear, shuffle and repeat; it resumes where it was left.
- Audio: libmpv with crossfade (two players), speed, pitch apart from speed, boost to 300%, ReplayGain with pre-amp,
  exclusive audio; Audio info as a signal path with the output device and badges. A play counts once 75% of the
  track has been heard.
- Lyrics, local only: tags, files beside the track and in the library and lyrics folders (the same matching rules),
  synced scrolling with the current line a third of the way down, click a line to seek, edit lyrics, lyrics settings
  (size range, alignment, any installed font).
- Now playing: the frosty animated background, the gradient or your own images, cover, links to the artist, album and
  genre, the audio format line, Lyrics | Queue, and the cover and title flying in from the play bar.
- Scrobbling: each play goes to Last.fm, ListenBrainz and a local JSONL log, each with its own retry queue.
- ListenBrainz, with your token from listenbrainz.org/settings: submitting listens and now playing, an offline queue,
  the profile in Settings; Recently played and Most played from your whole ListenBrainz history, matched to library
  files; the details popup for a track, artist or album; the Charts tab (this week, month or year, the last ones or
  all time, movement since the period before, the listening bars and the genre cloud); and the Insights view (weekday
  by hour, genres by hour, era, artists over time, artist countries, Year in Music).
- The look: cover colors (dynamic color) or the desktop accent (portal or `kdeglobals`) or a swatch, light, dark or
  system theme, the morphing play button, the wavy seek bar, pill buttons, the connected button group, segmented
  settings lists, the loading shape, the floating play bar (and its narrow-window layout).
- MPRIS 2 (media keys, the Plasma media widget), and no sleep while playing (the Inhibit portal).
- Tag editor (track and album, cover replace or remove), track info, keyboard shortcuts.

## Differences from the Flutter app

- The UI uses the desktop font (Noto Sans on Plasma), not Roboto, as a Plasma app should.
- Scrolling follows Plasma: a fixed step per mouse-wheel notch, and Flutter's touchpad feel.
- There are unit tests for the core but none for the UI; the UI was checked with QML drivers off-screen and by hand.

## Measurements

Off-screen, under Xvfb at 1920×1080, with Mesa's software renderer (llvmpipe) standing in for the GPU: every pixel a
GPU would draw is drawn on the CPU, so the CPU time spent rendering stands in for GPU time. The library is one song
with a cover and synced lyrics, playing to a null audio sink; 30 s per run, two runs each. Render cost is the CPU
time of llvmpipe plus the render thread, in % of one core.

| Scenario | Flutter, Impeller | Flutter, Skia | Qt Quick |
|---|---|---|---|
| Library, playing (the wave moves) | 137% (24 fps, 57 ms/frame) | 106% (24 fps, 45 ms/frame) | 39% (25 fps, 15.4–16 ms/frame) |
| Now playing, playing | 282% (18 fps, 150–162 ms/frame) | 176% (24 fps, 74–77 ms/frame) | 130% (28 fps, 47 ms/frame) |
| Now playing, paused | — | — | 53% (12 fps, 44 ms/frame) |
| Paused in the library | ~0 | ~0 | 0 (no frames) |
| Now playing, playing, another window focused | — | — | 1.2% (0.2 fps: a frame per lyric line) |
| Minimized while playing | — | — | 0 |

The Qt Quick column predates two changes: the seek wave now moves at the display's refresh rate (it was 24 fps), and
the window keeps animating while it is on screen but not focused (only minimized or hidden does it stop drawing). Both
raise the cost of the rows where the wave moves, and of the "another window focused" one; they have not been measured
again.

On a real GPU these costs are a fraction of what they are here, and their ratio may differ: llvmpipe is bound by
filling pixels, which a GPU does cheaply. LOCAL-TEST.md has the numbers measured on a real GPU (a Radeon 780M): there
the Qt port uses about 3–5× less GPU and about half the CPU while something moves.
