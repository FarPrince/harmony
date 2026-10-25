# Harmony on Qt Quick (Rust + QML)

An experimental port of Harmony's UI to Qt Quick, the toolkit KDE Plasma itself is built on, with the app logic in
Rust ([cxx-qt](https://github.com/KDAB/cxx-qt) bridges the two). It keeps the Flutter app's Material 3 Expressive look
and reads and writes the same files (`~/.local/share/harmony`: `library.json`, `config.json`, `covers/`), so both
builds share one library, one queue and one set of settings.

The point of the port is drawing cost. Flutter redraws the whole window for every frame. Qt Quick keeps a retained
scene graph: an unchanged frame costs nothing, and a moving wave only moves an already uploaded layer.

## Build and run

Needs Rust (1.85 or newer), Qt 6.4 or newer (Quick, Quick Controls, Quick Shapes, Shader Tools for `qsb`) and libmpv.

```bash
# Fedora
sudo dnf install qt6-qtdeclarative-devel qt6-qtshadertools-devel mpv-libs-devel rust cargo
# Debian / Ubuntu
sudo apt install qt6-declarative-dev qt6-shadertools-dev qml6-module-qtquick-shapes qml6-module-qtquick-controls \
  qml6-module-qtquick-dialogs qml6-module-qtquick-layouts libmpv-dev cargo

cd kde
QMAKE=$(command -v qmake6 || echo /usr/lib/qt6/bin/qmake) cargo build --release
./target/release/harmony-kde            # --size 1920x1080 sets the window size
```

`HARMONY_DATA` points it at another data folder, as for the Flutter app. If `qsb` is not at `/usr/lib/qt6/bin/qsb`,
set `QSB`.

## Layout

```
src/core/     library (lofty tags, covers, scanning), lyrics and their matching, queue, player (libmpv),
              Material colors (material-colors), MPRIS / accent portal / inhibit (zbus)
src/app.rs    the app's state and behavior, apart from Qt
src/bridge.rs the Backend singleton and the list models QML sees
qml/          Theme, Nav (pages, history, selection, the slow clock), the shell, pages, Now playing, panels
shaders/      the rounded cover corners and the frosty background (compiled to .qsb at build time)
```

## What is ported

- Library: tracks (sortable columns), albums, artists, genres, recently added, recently played and most played (local
  counts), live search with artists, albums and tracks, album / artist / genre pages, scanning, refresh and reindex,
  refresh on launch, visible tabs, statistics.
- Selecting several (Ctrl+click, Shift+click, the check box on tiles), the selection bar and menu.
- Queue: play next, add, remove, drag to reorder, clear, shuffle and repeat; it resumes where it was left.
- Audio: libmpv with crossfade (two players), speed, pitch apart from speed, boost to 300%, ReplayGain with pre-amp,
  exclusive audio; Audio info.
- Lyrics, local only: tags, files beside the track and in the library and lyrics folders (the same matching rules),
  synced scrolling with the current line a third of the way down, click a line to seek, edit lyrics, lyrics settings.
- Now playing: the frosty animated background (or the gradient), cover, links to the artist, album and genre, the
  audio format line, Lyrics | Queue.
- The look: cover colors (dynamic color) or the desktop accent (portal or `kdeglobals`) or a swatch, light, dark or
  system theme, the morphing play button, the wavy seek bar, pill buttons, the connected button group, segmented
  settings lists, the loading shape, the floating play bar.
- MPRIS 2 (media keys, the Plasma media widget), and no sleep while playing (the Inhibit portal).
- Tag editor (track and album, cover replace or remove), track info, keyboard shortcuts.

## Not ported yet

Last.fm (scrobbling, history pages, charts, the report, details), artist pictures from Deezer, Now playing's
"Images" background and the choice of any installed font for lyrics, the cover-and-title flight between the play bar
and Now playing, and the narrow-window layout of the play bar. There are unit tests for the core (queue, lyrics,
artist splitting, formatting) but none for the UI yet.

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

On a real GPU these costs are a fraction of what they are here, and their ratio may differ: llvmpipe is bound by
filling pixels, which a GPU does cheaply.
