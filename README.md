# Harmony

A local music player for the Linux desktop, with a Qt Quick interface and a Rust core ([cxx-qt](https://github.com/KDAB/cxx-qt) joins the two), in **Material 3 Expressive**. Developed on Fedora KDE (Wayland); **Linux only**.

Playback uses libmpv, tags are read with lofty, and your library is stored as JSON in `~/.local/share/harmony`.

Up to 1.2.0 Harmony was a Flutter app. From 2.0.0 it is the Qt port in [`kde/`](kde/README.md), which does everything
the Flutter app did with 3–5 times less GPU use, and reads the same data folder: upgrading keeps your library, queue,
settings and Last.fm sign-in. The Flutter code is in the history, up to the `v1.2.0` tag.

## Install

**RPM (Fedora, x86_64)**: download `harmony-<version>-1.<dist>.x86_64.rpm` from the [Releases page](https://github.com/FarPrince/harmony/releases) and install it, or upgrade a 1.x install with it:

```bash
sudo dnf install ./harmony-2.2.0-1.fc44.x86_64.rpm
```

It pulls in Qt 6, libmpv and curl. The RPM is built on Fedora 44 and tied to its Qt version; other Fedora releases need a rebuild (see [Packaging](#packaging)). It installs a `harmony` command, a menu entry and the icon.

**From source**: see [kde/README.md](kde/README.md#build-and-run). Add music in **Settings → Library**.

## Features

- **Library**: tracks, albums, artists, genres, recently added, recently played and most played (each tab can be hidden in Settings), live search, sortable lists, a collapsible sidebar (it hides itself in Now playing). Artist tags such as "RAYE, Al Green" are split and linked separately. Refresh (new and deleted files) and Reindex (rebuild), optionally on launch. Settings shows library statistics.
- **Select several**: Ctrl+click picks tracks, albums, artists or genres (or a mix, on the search page), Shift+click picks a range, and album, artist and genre tiles show a check box on hover. A bar at the bottom plays, shuffles, plays next or adds them all to the queue; right-clicking something picked opens the same actions. Esc or a new page clears the selection.
- **Queue**: drag to reorder, play next, remove, shuffle and repeat. A page's Play button plays its tracks in the order shown with shuffle off; Shuffle turns shuffle on and starts on a random track. The queue resumes on launch.
- **Audio control panel** (play bar): speed, pitch, volume boost up to 300%, crossfade 2–30 s, ReplayGain (track or album) with pre-amp, exclusive audio. **Audio info** shows the signal path from the file to the output device.
- **Lyrics (local only)**: from tags, `.lrc`, [Lyricsfile](https://github.com/tranxuanthang/lrcget/blob/main/LYRICSFILE_CONCEPT.md) (`.lyricsfile`) and `.txt` files beside the track (several name patterns), your library folders and extra lyrics folders. Synced scrolling; click a line to seek; edit lyrics in the app. Nothing touches the network.
- **Now playing**: an animated frosty background (or a gradient, or your own images), animated track transitions, clickable artist, album and genre, and lyrics settings (size range, alignment, any installed font, palette, auto-open, audio format line). Lyrics and Queue share one pane.
- **MPRIS 2**: media keys, the KDE Plasma media widget, the lock screen and `playerctl`.
- **Stays awake**: while music plays the computer does not go to sleep, and with the window focused the screen does not lock or blank either (through the freedesktop Inhibit portal). With another window focused the screen blanks and locks as usual and the music keeps playing; nothing is blocked while paused.
- **Last.fm**: bring your own API key and secret (last.fm/api/account/create) and sign in through the browser. Now playing, scrobbles at half the track length or 4 minutes, and an offline retry queue. Optionally Recently played and Most played show your Last.fm history.
- **Charts** (needs a Last.fm login): your top tracks, albums and artists for 1 week to all time or a custom range of days, how far each moved since the period before, the scrobbles as a bar graph and a cloud of your top tags. A chart opens on the whole page from its header. The **Report** shows a period in the manner of Last.fm's year in music.
- **Last.fm details** for a track, an artist or an album: tags, your scrobbles, listeners and the article; an artist's top tracks, top albums and similar artists, and an album's track list.
- **Artist pictures**: a local `artist.jpg`/`folder.jpg` first, else Deezer's public search (exact name match only, cached).
- **Tag editor**: title, artist, album, album artist, genre, year, track, disc and cover art (replace or remove). "Edit album tags" applies to every track.
- **Look**: cover colors or the desktop accent (portal or `kdeglobals`) or a swatch, light, dark or system theme, spring motion, a play button that morphs from a circle to a rounded square, a wavy seek bar, pill buttons and a floating play bar. The UI uses the desktop font. The layout follows Material 3's window size classes, down to 360 px wide: a navigation bar and a mini player on a compact window (under 600 px), a collapsed rail on a medium one, and Now playing in two panes from 840 px or one at a time (Cover, Lyrics, Queue) below that. Layout changes spring or fade through. The window reopens at the size it was closed at, or maximized.

### Play history and Last.fm

Harmony keeps two separate records and never merges them.

- **Local**: a play counts once three quarters of the track have been heard. It raises the track's play count and sets its last-played time (saved with the library). The Plays total in Settings, the Plays line in the track info and the "Play count" sort always use these local numbers.
- **Last.fm**: when connected and "Scrobble plays and send now playing" is on, Harmony sends "now playing" when a track starts and a scrobble at half its length (at most 4 minutes; tracks under 30 s are skipped). Scrobbles wait in an offline queue (up to 500).
- **Recently played / Most played** with "Use Last.fm for Recently played and Most played" **on**: Recently played lists your latest 1,000 Last.fm plays, each song once, with when it was played ("Now", "3 min ago", "Yesterday", then a date). Most played lists your top 1,000 songs with Last.fm's play counts. Every Last.fm entry is listed with its album, length and cover where Last.fm has them. Entries that match a file in the library (by title and artist, ignoring notes such as "(From …)") play as usual; the rest show a cloud icon and cannot be played. For a song in both, the later of Last.fm's time and the local one is shown, and the song that is playing says "Now". The subtitle reads "791 tracks from Last.fm · 735 in your library".
- Same pages with the setting **off**: only local files, with when they were played (Recently played) or how many times (Most played).
- **Refreshing**: opening Recently played reloads the recent list when it is over 30 s old; Most played reloads when over 5 minutes old; "Refresh from Last.fm" reloads both. The last result is cached on disk.
- **No syncing**: Last.fm history is never copied into the local counts, and plays made before connecting or with scrobbling off are never sent. With scrobbling off and history on, plays here do not add new rows to Recently played. Local counting and scrobbling use different trigger points, so the local count can be higher than Last.fm's.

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
| Esc | Clear the selection, else back |

**Left out on purpose:** Discord Rich Presence, a Plus subscription, playlists, favorites, other languages (English only, American spelling).
**Not supported:** Windows, macOS and Android.

## Packaging

```bash
kde/scripts/build-rpm.sh    # builds the release binary, then kde/target/rpm/RPMS/x86_64/harmony-<version>-1.<dist>.x86_64.rpm
```

Needs `rpm-build`. The spec is `kde/packaging/harmony.spec`; the version comes from `kde/Cargo.toml`. To regenerate the icon: `scripts/make_icon.py` (needs ImageMagick).

## Project layout

```
kde/             the app: Rust core, QML interface, shaders, packaging (see kde/README.md)
assets/icon/     app icon (the SVG is installed; PNG renders as well)
scripts/         icon and sample-music generators, and with-private-bus.sh for tests that need their own D-Bus session
```

## Notes

- Last.fm credentials are stored in `~/.local/share/harmony/config.json` in plain text.
- No license has been chosen for this project yet.
