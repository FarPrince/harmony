<h1 align="center">Harmony</h1>

<p align="center">
  <b>A local music player for the Linux desktop, in Material 3 Expressive.</b><br>
  Qt Quick interface over a Rust core. Developed on Fedora KDE (Wayland). Linux only.
</p>

<p align="center">
  <img src="docs/images/library.png" width="760" alt="The Harmony library, showing the Albums page with cover art and the player bar along the bottom">
</p>

<p align="center">
  <img src="docs/images/now-playing.png" width="760" alt="The Now playing page, with the cover, track details and time-synced lyrics">
</p>

Playback uses libmpv, tags are read with lofty, and your library is stored as JSON in `~/.local/share/harmony`. Your library and lyrics stay on your machine. The network is used only for the extras you turn on (ListenBrainz, Last.fm, artist pictures).

## Highlights

- **Library:** tracks, albums, artists, genres, recently added, recently played and most played, with live search and sortable lists.
- **Queue and audio:** drag to reorder, crossfade, ReplayGain, speed, pitch and a volume boost up to 300%, plus an **Audio info** view of the signal path.
- **Local lyrics:** from tags, `.lrc`, `.lyricsfile` and `.txt`, with synced scrolling. Nothing touches the network.
- **Now playing:** animated frosty background, clickable artist and album, lyrics and queue in one pane.
- **Desktop integration:** MPRIS 2 (media keys, Plasma widget, `playerctl`), stays awake while playing, follows your Plasma accent.
- **Listening stats:** ListenBrainz listens, charts and insights, optional Last.fm scrobbling and a local scrobble log.
- **Tag editor** for title, artist, album, genre, year, track, disc and cover art.

## Install

**Fedora (x86_64 RPM):** download `harmony-<version>-1.<dist>.x86_64.rpm` from the [Releases page](https://github.com/FarPrince/harmony/releases), then:

```bash
sudo dnf install ./harmony-2.3.2-1.fc45.x86_64.rpm
```

It pulls in Qt 6, libmpv and curl, and adds a `harmony` command, a menu entry and the icon. The RPM is built on Fedora 45 and tied to its Qt version, so other Fedora releases need a rebuild (see [Packaging](#packaging)). Then add your music in **Settings → Library**.

**From source:** see [kde/README.md](kde/README.md#build-and-run).

Up to 1.2.0 Harmony was a Flutter app. From 2.0.0 it is the Qt port in [`kde/`](kde/README.md), with 3–5 times less GPU use, and it reads the same data folder, so upgrading keeps your library, queue, settings and Last.fm sign-in. The Flutter code is in the history, up to the `v1.2.0` tag.

<details>
<summary><h2>Features</h2></summary>

- **Library**: tracks, albums, artists, genres, recently added, recently played and most played (each tab can be hidden in Settings), live search, sortable lists, a collapsible sidebar (it hides itself in Now playing). Artist tags such as "RAYE, Al Green" are split and linked separately. Refresh (new and deleted files) and Reindex (rebuild), optionally on launch. Settings shows library statistics.
- **Select several**: Ctrl+click picks tracks, albums, artists or genres (or a mix, on the search page), Shift+click picks a range, and album, artist and genre tiles show a check box on hover. A bar at the bottom plays, shuffles, plays next or adds them all to the queue; right-clicking something picked opens the same actions. Esc or a new page clears the selection.
- **Queue**: drag to reorder, play next, remove, shuffle and repeat. A page's Play button plays its tracks in the order shown with shuffle off; Shuffle turns shuffle on and starts on a random track. The queue resumes on launch.
- **Audio control panel** (play bar): speed, pitch, volume boost up to 300%, crossfade 2–30 s, ReplayGain (track or album) with pre-amp, exclusive audio. **Audio info** shows the signal path from the file to the output device.
- **Lyrics (local only)**: from tags, `.lrc`, [Lyricsfile](https://github.com/tranxuanthang/lrcget/blob/main/LYRICSFILE_CONCEPT.md) (`.lyricsfile`) and `.txt` files beside the track (several name patterns), your library folders and extra lyrics folders. Synced scrolling; click a line to seek; edit lyrics in the app. Nothing touches the network.
- **Seamless style** (Settings → Appearance → Style): no panels. The window takes the playing cover's colors in one continuous gradient, selected rows are a soft wash, the play bar is a dark rounded bar, and Now playing seeks on the track's waveform (decoded once per track in the background).
- **Now playing**: an animated frosty background (or a gradient, or your own images), animated track transitions, clickable artist, album and genre, and lyrics settings (size range, alignment, any installed font, palette, auto-open, audio format line). Lyrics and Queue share one pane.
- **MPRIS 2**: media keys, the KDE Plasma media widget, the lock screen and `playerctl`.
- **Stays awake**: while music plays the computer does not go to sleep, and with the window focused the screen does not lock or blank either (through the freedesktop Inhibit portal). With another window focused the screen blanks and locks as usual and the music keeps playing; nothing is blocked while paused.
- **ListenBrainz**: paste your user token (listenbrainz.org/settings). Now playing, listens at half the track length or 4 minutes, and an offline retry queue. Optionally Recently played and Most played show your ListenBrainz history. (Last.fm moved everything but scrobbling behind a paid API key in December 2026, so Harmony moved to ListenBrainz; Scrobbling to it is still free.)
- **Scrobbling**: every play also goes to **Last.fm** (your own API key and secret, connected in Settings: now playing and scrobbles, with its own retry queue) and to a **local log**, `~/.local/share/harmony/scrobbles.jsonl` or the file set in Settings, one JSON line a play in Pano Scrobbler's export format. Last.fm, ListenBrainz and the log are switched on separately, work in the background and do not wait for or depend on each other. What cannot be sent or written (up to 500 plays each) is kept on disk and retried every 5 minutes, with the next play and at the next start. If another scrobbler such as Pano also watches Harmony, turn Harmony off there, or every play is recorded twice.
- **Charts** (needs a ListenBrainz token): your top tracks, albums and artists for this week, month or year, the last ones, or all time, how far each moved since the period before (for the current week, month and year), the listens as a bar graph and a cloud of your top genres. A chart opens on the whole page from its header. **Insights** adds when you listen (weekday by hour), genres through the day, the era your music is from, how your top artists came and went, where they are from, and ListenBrainz's own Year in Music.
- **ListenBrainz details** for a track, an artist or an album: tags and length, an artist's origin, listeners and listens, and its top tracks and albums. (ListenBrainz has no article text, similar artists or per-song counts for you.)
- **Artist pictures**: a local `artist.jpg`/`folder.jpg` first, else Deezer's public search (exact name match only, cached).
- **Tag editor**: title, artist, album, album artist, genre, year, track, disc and cover art (replace or remove). "Edit album tags" applies to every track.
- **Look**: cover colors or the desktop accent (portal or `kdeglobals`) or a swatch, light, dark or system theme, spring motion, a play button that morphs from a circle to a rounded square, a wavy seek bar, pill buttons and a floating play bar. The UI uses the desktop font. The layout follows Material 3's window size classes, down to 360 px wide: a navigation bar and a mini player on a compact window (under 600 px), a collapsed rail on a medium one, and Now playing in two panes from 840 px or one at a time (Cover, Lyrics, Queue) below that. Layout changes spring or fade through. The window reopens at the size it was closed at, or maximized.

### Play history and ListenBrainz

Harmony keeps two separate records and never merges them.

- **Local**: a play counts once three quarters of the track have been heard. It raises the track's play count and sets its last-played time (saved with the library). The Plays total in Settings, the Plays line in the track info and the "Play count" sort always use these local numbers.
- **ListenBrainz**: when connected and "Submit listens and send now playing" is on, Harmony sends "now playing" when a track starts and a listen at half its length (at most 4 minutes; tracks under 30 s are skipped). Listens wait in an offline queue (up to 500).
- **Recently played / Most played** with "Use ListenBrainz for Recently played and Most played" **on**: Recently played lists your latest 1,000 ListenBrainz listens, each song once, with when it was played ("Now", "3 min ago", "Yesterday", then a date). Most played lists your top 1,000 songs with ListenBrainz's play counts. Every entry is listed with its album, length and cover where ListenBrainz has them. Entries that match a file in the library (by title and artist, ignoring notes such as "(From …)") play as usual; the rest show a cloud icon and cannot be played. For a song in both, the later of ListenBrainz's time and the local one is shown, and the song that is playing says "Now". The subtitle reads "791 tracks from ListenBrainz · 735 in your library".
- Same pages with the setting **off**: only local files, with when they were played (Recently played) or how many times (Most played).
- **From the scrobble log**: when the log file (or a file listed under "Also read these files" in Settings, such as another device's log synced by Syncthing) has plays, Recently played and Most played read those files first, with the same lists as above, and ListenBrainz is asked only when they have none. Plays found in two files count once. "Use the log for Recently played and Most played" turns this off. "Import Last.fm export…" merges a Last.fm CSV (uts, artist, album, track columns) into the log, oldest first, skipping plays the log has, after copying the old file to `<name>.bak`.
- **Refreshing**: opening Recently played reloads the recent list when it is over 30 s old; Most played reloads when over 5 minutes old; "Refresh from ListenBrainz" reloads both. The last result is cached on disk.
- **No syncing**: ListenBrainz history is never copied into the local counts, and plays made before connecting or with submitting off are never sent. With submitting off and history on, plays here do not add new rows to Recently played. Local counting and submitting use different trigger points, so the local count can be higher than ListenBrainz's.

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

</details>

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

- The Last.fm secret and session, and the ListenBrainz token, are stored in `~/.local/share/harmony/config.json` in plain text.
- Licensed under GPL-3.0-or-later (see [LICENSE](LICENSE)). The vendored `qt-build-utils` (KDAB) is `MIT OR Apache-2.0`, which is compatible.
