# Harmony

A local music player for the Linux desktop, written in Flutter/Dart. It is modelled on Harmonoid v0.3.32 (reconstructed from analysis of the installed binary) and restyled in **Material 3 Expressive**. Developed on Fedora KDE (Wayland); **Linux only**.

Playback uses libmpv (`media_kit`), tags are read with `audio_metadata_reader`, and your library is stored as JSON in `~/.local/share/harmony`.

## Install

**RPM (Fedora, x86_64)** — download `harmony-<version>-1.<dist>.x86_64.rpm` from the [Releases page](https://github.com/FarPrince/harmony/releases) and install it:

```bash
sudo dnf install ./harmony-1.0.1-1.fc44.x86_64.rpm      # pulls in mpv-libs and gtk3
```

The RPM is built on Fedora 44; other Fedora releases may need a rebuild (see [Packaging](#packaging)). The package installs the app to `/usr/lib64/harmony`, a `harmony` command, a menu entry and the icon.

**From source** (needs `mpv-libs`, GTK3 development headers, clang, cmake, ninja and Flutter):

```bash
export PATH=$HOME/development/flutter/bin:$PATH
flutter pub get
flutter run -d linux
# or install the release build for the current user (menu entry, ~/.local/bin/harmony, icon):
flutter build linux --release && ./scripts/install.sh      # remove with ./scripts/install.sh --remove
```

Add music in **Settings → Library**.

## Features

- **Library**: tracks, albums, artists, genres, recently added, recently played and most played (each tab can be hidden in Settings), live search, sortable lists, a collapsible sidebar (it hides itself in Now playing). Artist tags such as "RAYE, Al Green" are split and linked separately. Refresh (new and deleted files) and Reindex (rebuild), optionally on launch. Settings shows library statistics.
- **Queue**: drag to reorder, play next, remove, shuffle and repeat (shuffle starts on a random track).
- **Audio control panel** (play bar): speed, pitch, volume boost up to 300%, crossfade 2–30 s, ReplayGain (track or album) with pre-amp, exclusive audio. The queue resumes on launch.
- **Lyrics (local only)**: from tags, `.lrc`/`.txt` files beside the track (several name patterns), your library folders and extra lyrics folders. Synced scrolling; click a line to seek. Nothing touches the network.
- **Now playing**: an animated frosty background (or a gradient, or your own images), animated track transitions, clickable artist, album and genre, and lyrics settings (size range, alignment, font, palette, auto-open, audio format line).
- **MPRIS 2**: media keys, the KDE Plasma media widget, the lock screen and `playerctl`, with metadata, cover art URLs and `Seeked`/`PropertiesChanged`.
- **Last.fm**: bring your own API key and secret (last.fm/api/account/create); both are saved as you type and Connect enables once both are filled. Browser authorisation, "now playing", scrobbles at half the track length or 4 minutes, and an offline retry queue. Optionally the Recently played and Most played pages show your Last.fm history (see below).
- **Artist images**: local `artist.jpg`/`folder.jpg` first, otherwise Deezer's public search (exact name match only, cached, can be disabled).
- **Tag editor**: title, artist, album, album artist, genre, year, track, disc and cover art (replace or remove). "Edit album tags" applies to every track.
- **File dialogs**: KDE's own dialog through the desktop portal, falling back to kdialog, zenity and then an in-app browser.
- **Narrow windows**: below 900 px the sidebar and play bar rearrange; the audio panels and volume stay reachable.

### Play history and Last.fm

Harmony keeps two separate records and never merges them.

- **Local**: a play counts once each time a track starts, after 30 s or half its length, whichever comes first. It raises the track's play count and sets its last-played time (saved with the library). The Plays total in Settings, the Plays line in the track info and the "Play count" sort always use these local numbers.
- **Last.fm**: when connected and "Scrobble plays and send now playing" is on, Harmony sends "now playing" when a track starts and a scrobble at half its length (at most 4 minutes; tracks under 30 s are skipped). Scrobbles wait in an offline queue (up to 500).
- **Recently played / Most played** with "Use Last.fm for Recently played and Most played" **on**: Recently played lists your latest 1,000 Last.fm plays, each song once, with when it was played ("Now", "3 min ago", "Yesterday", then a date). Most played lists your top 1,000 songs with Last.fm's play counts. Every Last.fm entry is listed with its album, length and cover where Last.fm has them. Entries that match a file in the library (by title and artist, ignoring notes such as "(From …)") play as usual; the rest show a cloud icon and cannot be played. For a song in both, the later of Last.fm's time and the local one is shown, and the song that is playing says "Now". The subtitle reads "791 tracks from Last.fm · 735 in your library".
- Same pages with the setting **off**: only local files, with when they were played (Recently played) or how many times (Most played).
- **Refreshing**: opening Recently played reloads the recent list when it is over 30 s old; Most played reloads when over 5 minutes old; "Refresh from Last.fm" reloads both. The last result is cached on disk.
- **No syncing**: Last.fm history is never copied into the local counts, and plays made before connecting or with scrobbling off are never sent. With scrobbling off and history on, plays here do not add new rows to Recently played. Local counting and scrobbling use different trigger points, so the local count can be higher than Last.fm's.

### Look

- **Material 3 Expressive**, built by hand in `lib/ui/expressive.dart` because Flutter ships no Expressive widgets yet: spring motion tokens, an extended shape scale, emphasized type, pill buttons that squash when pressed, a connected button group, a play button that morphs from a circle to a rounded square, a wavy seek bar (it only travels while playing and honors reduced motion), segmented settings lists, a morphing loading shape and a floating player dock.
- **Colors** come from `lib/core/palette.dart`: the primary family follows your accent or the current cover, and the secondary and tertiary families use Expressive's contrasting hues.
- **Desktop accent**: read from the freedesktop portal (KDE Plasma 6, GNOME 47+, live updates) or `kdeglobals`. Choose Settings → Accent → the desktop swatch to follow it, or pick any color.
- **App icon** (`assets/icon/harmony.svg`): a squircle tile with a round record, a dark label and a rounded play triangle. It is generated by `scripts/make_icon.py`; `RecordIcon` draws the same artwork in code. Plasma paints the record with the system highlight color, the one it uses for its own icons, in the launcher, taskbar and notifications. This only works for the SVG: KDE prefers a sized PNG over an SVG, which would freeze the fallback orange, so the install scripts ship the SVG alone and remove old PNGs. Other desktops show the orange.

### Keyboard shortcuts

They are ignored while you type in a field or a dialog is open.

| Key | Action |
|---|---|
| Space | Play / pause |
| ← / → | Seek 5 s (stops at the start and the end of the track) |
| Shift + ← / → | Previous / next track |
| ↑ / ↓ | Volume |
| M, S, R | Mute, shuffle, repeat |
| L, Q | Open Now playing on lyrics, or on the queue |
| B | Collapse or expand the sidebar |
| / or Ctrl + F | Focus search |
| Ctrl + ← / → | Back / forward between pages |
| Esc | Back |

**Left out on purpose:** Discord Rich Presence, a Plus subscription (and the Supabase login that goes with it), playlists, favorites, other languages (English only, American spelling).
**Not supported:** Windows, macOS and Android.

## Development

```bash
export PATH=$HOME/development/flutter/bin:$PATH
dart format lib test integration_test test_driver
flutter analyze
scripts/with-private-bus.sh flutter test   # 171 tests
```

- Run the tests inside a private D-Bus session: the MPRIS, portal and accent tests talk to a real D-Bus session. They must never run on your own session bus, or the real file chooser would open on your screen (those tests skip themselves without a private bus). `scripts/with-private-bus.sh COMMAND` is `dbus-run-session -- COMMAND` plus a cleanup step: `dbus-run-session` stops only the bus, so the services it started (`ksecretd`, `xdg-desktop-portal`) keep running and every plain run leaves a couple behind (about 25 MB each; a day of test runs piled up to over 100 of them). The script stops everything that carries the session's bus address when the command ends, and nothing else. `scripts/perf.sh` uses it too.
  If you ran plain `dbus-run-session` anyway, look for stray `ksecretd` and `xdg-desktop-portal` processes started long after your login (`ps -eo pid,etimes,comm | grep -E 'ksecretd|xdg-desktop'`), whose environment (`tr '\0' '\n' < /proc/PID/environ | grep DBUS_SESSION`) shows a `/tmp/dbus-…` address instead of your normal `/run/user/<uid>/bus`.
- Some tests copy a small sample library. `scripts/gen-test-music.sh` creates it in `./test-music` the first time it is needed (it needs `ffmpeg`).
- Two real-D-Bus tests (the file chooser and the accent portal) can fail under the load of a full parallel run, for example with "Too many open files" when the inotify instance limit (`fs.inotify.max_user_instances`, 128 by default) is used up next to a busy desktop. They pass when run alone; `flutter test --concurrency=3` keeps a full run clean.

### Performance

The goal is no frame over the 16.7 ms budget (60 fps) in any interaction. What keeps it there:

- Nothing that touches the disk or decodes pixels runs on the UI thread. Cover and artist-picture lookups, cover-palette extraction and tag reads go through `lib/core/io_pool.dart` (background isolates, three at a time, newest request first).
- Lists never rebuild what did not change. Sorted lists are memoized per library revision, a track row listens only to "is this the playing track", hidden pages stop rebuilding while Now playing is open, and the lyrics build a window around the current line instead of all lines.
- Font weights are laid out once at startup (`lib/ui/warmup.dart`); the first use of each weight otherwise costs about 9 ms on Linux.
- Images decode into a few fixed size buckets, so resizing a grid or animating the sidebar never re-decodes covers.

Measure it with the off-screen benchmark. It uses a private D-Bus session and a virtual KWin display (no window appears on your desktop), a copy of your library and a fake audio backend, so nothing plays:

```bash
scripts/perf.sh <label>                    # → build/perf-<label>.txt, screenshots in build/shots-<label>/
PERF_DPR=1.5 scripts/perf.sh <label>       # lay out at a typical HiDPI laptop size (1504×1002 logical)
PERF_SIZE=860x820 scripts/perf.sh <label>  # a narrow window
```

Other switches: `PERF_CPU=slug,slug` (CPU samples per scenario), `PERF_TRACE=slug` (timeline), `PERF_NOWARM=1`, `HARMONY_IMPELLER=0` (Skia instead of Impeller). `scripts/trace_summary.py` summarizes a timeline. Do not run tests or the analyzer while it runs, and check the machine is quiet first: other load skews the numbers. Environment variables the app itself reads: `HARMONY_DATA` (data folder), `HARMONY_WINDOW_SIZE` (`WxH`) and `HARMONY_HEADERBAR=1` (GTK header bar).

### Packaging

```bash
scripts/build-rpm.sh        # builds the release bundle, then build/rpm/RPMS/x86_64/harmony-<version>-1.<dist>.x86_64.rpm
```

Needs `rpm-build`. The spec is `packaging/harmony.spec`; the version comes from `pubspec.yaml`. To regenerate the icon and its PNG sizes: `scripts/make_icon.py` (needs ImageMagick).

## Project layout

```
lib/core/        library, player, queue, MPRIS, Last.fm, lyrics, palette, desktop accent, file chooser, background I/O
lib/ui/          shell, pages, Now playing, panels, settings, and the Expressive component layer (expressive.dart)
linux/           GTK runner (window, icon lookup)
assets/icon/     app icon (SVG, plus PNG renders for the bundle)
test/            unit and widget tests (a fake audio backend in helpers.dart)
integration_test/, test_driver/, scripts/perf.sh   the off-screen frame-time benchmark
packaging/       RPM spec
scripts/         install, RPM build, icon and sample-music generators
```

## Notes

- Last.fm credentials are stored in `~/.local/share/harmony/config.json` in plain text.
- MP3: the underlying tag reader reports album artist as track artist; the scanner reads raw ID3 frames to tell them apart.
- No license has been chosen for this project yet.
