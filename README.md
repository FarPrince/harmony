# Harmony

A local music player for the Linux desktop, written in Flutter/Dart. It is modelled on Harmonoid v0.3.32 (reconstructed from analysis of the installed binary) and restyled in **Material 3 Expressive**. Developed on Fedora KDE (Wayland); **Linux only**.

Playback uses libmpv (`media_kit`), tags are read with `audio_metadata_reader`, and your library is stored as JSON in `~/.local/share/harmony`.

An experimental port of the UI to Qt Quick, with a Rust core, is in [`kde/`](kde/README.md). It shares the data folder with this app.

## Install

**RPM (Fedora, x86_64)** — download `harmony-<version>-1.<dist>.x86_64.rpm` from the [Releases page](https://github.com/FarPrince/harmony/releases) and install it:

```bash
sudo dnf install ./harmony-1.2.0-1.fc44.x86_64.rpm      # pulls in mpv-libs and gtk3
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
- **Select several**: Ctrl+click picks tracks, albums, artists or genres (or a mix, on the search page), Shift+click picks a range, and album, artist and genre tiles show a check box on hover; once something is picked a plain click picks too. A bar at the bottom plays, shuffles, plays next or adds them all to the queue (albums, artists and genres in their pages' order, in the order picked); right-clicking something picked opens the same actions. Esc or a new page clears the selection.
- **Queue**: drag to reorder, play next, remove (the row goes at once), shuffle and repeat. A page's Play button plays its tracks in the order shown (Recently added: newest first) with shuffle off; Shuffle turns shuffle on and starts on a random track. In Now playing, Clear queue sits in the queue's top-right corner with the rows fading out under it.
- **Audio control panel** (play bar): speed, pitch, volume boost up to 300%, crossfade 2–30 s, ReplayGain (track or album) with pre-amp, exclusive audio. The queue resumes on launch.
- **Lyrics (local only)**: from tags, `.lrc`/`.txt` files beside the track (several name patterns), your library folders and extra lyrics folders. Synced scrolling; click a line to seek. Nothing touches the network.
- **Now playing**: an animated frosty background (or a gradient, or your own images), animated track transitions, clickable artist, album and genre, and lyrics settings (size range, alignment, font, palette, auto-open, audio format line). Lyrics and Queue share one pane: the current lyric and the playing song start at the same height, a third of the way down, and both fade softly toward the top and bottom.
- **MPRIS 2**: media keys, the KDE Plasma media widget, the lock screen and `playerctl`, with metadata, cover art URLs and `Seeked`/`PropertiesChanged`.
- **Stays awake**: while music plays the computer does not go to sleep, and if the window is focused too the screen does not lock or turn off (through the freedesktop Inhibit portal; a song playing in the background still lets the screen lock, and nothing is blocked while paused or stopped).
- **Last.fm**: bring your own API key and secret (last.fm/api/account/create); both are saved as you type and Connect enables once both are filled. Browser authorisation, "now playing", scrobbles at half the track length or 4 minutes, and an offline retry queue. Optionally the Recently played and Most played pages show your Last.fm history (see below).
- **Charts** (needs a Last.fm login): your top artists, albums and tracks for 1 week, 1 month, 3 months, 6 months, 1 year, all time or a custom range of days (it opens ready for typing the dates, such as 01/01/2010, with a calendar one tap away). The three charts (tracks, albums, artists) sit side by side, each scrolling on its own; click a chart's header and its card grows to the full width while the others shrink away, and the chart opens alone on the whole page as that same card, as wide as the page and as tall as its rows, so nothing jumps when the page takes over (the header's shrink icon brings it back, the card shrinking to its place). Changing the period, or switching between the charts and the report, fades the old content out and the new in (bars grow to their height); with animations switched off in the system everything just changes. Every entry shows how far it moved since the period before. Above them: the scrobbles over the period as a bar graph (the count on top of each bar, the time under it, and how the total compares with the period before) and a cloud of your top tags. The **Report** button shows a report of the period in the manner of Last.fm's year in music: scrobbles against the period before, top and new artists, albums and tracks, when you listen, tags over time, a listening fingerprint and quick facts. Charts is a sidebar tab like the others and can be hidden in Settings.
- **Last.fm details**: for a track, its artist and its album: tags, your own scrobbles, listeners, total scrobbles and the Last.fm article, in the style of Pano Scrobbler's info sheet. An artist has one button that opens a second popup with tabs for its **top tracks, top albums and similar artists**, an album one that opens its **track list with the length of each track** (where Last.fm does not know a length and the album is in the library, the library's is used); a row of any of these opens the details of that entry on top. The top tracks show cover art: the library's own cover for a track it has, else the cover of the album Last.fm says the track is on. Open the details from the track menu, from a Last.fm history row, from a chart row, or with the "Last.fm details" button on an artist or album page. Each section folds up by its title. Settings → Last.fm also shows your totals (scrobbles, artists, albums, tracks).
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

### Popup menus

A menu opens right next to what opened it. The 3-dot button of a track opens its menu under the button, its right edge level with the button's (the button sits at the end of the row, so the menu grows leftwards); with no room below it opens above the button, and with room in neither direction it takes the larger side and scrolls, so it never covers the button. A right click or a long press opens the menu at the pointer (to its right on the left half of the window, to its left on the right half). The sort menu opens under its button and the lyrics alignment menu under its row. All of them use one helper, `showAnchoredMenu` in `lib/ui/widgets.dart`.

### Charts and Last.fm details

Everything here is read from Last.fm; nothing is copied into the library or into the local play counts.

- **Periods**: 1 week, 1 month, 3 months, 6 months and 1 year are Last.fm's own periods (`user.getTop*`, the top 100 and how many there are in all); all time is the same without a start. **Custom** asks for two days with Flutter's date range picker, which opens in typing mode (the start date is selected, so a date such as 01/01/2010 can be typed at once; the calendar button in its corner switches to a calendar). A custom range has no name at Last.fm, so everything played in it is requested (`user.getWeekly*Chart` with a start and end time) and the top 100 kept. Last.fm cuts one such reply at 1,000 entries, so a range with more is requested in halves (and those in halves, if need be) and the parts are added up: the counts of artists, albums and tracks are exact whatever the length.
- **Arrows**: a second request for the period of the same length just before. ▲ and ▼ are places gained or lost, a dash is the same place, "New" was not charted before. All time has nothing before it, so no arrows; if the request fails the list is shown without them. When the period before had more than 1,000 entries, Last.fm's reply for it is cut, so an entry it lacks gets no arrow rather than a "New" it may not deserve.
- **Opening a chart**: there is no All / Artists / Albums / Tracks button group. The panels are, left to right, tracks, albums and artists; click a panel's header to open that chart alone (its card grows, the others shrink and fade; a list scrolled down goes back to its top as the card grows); the header of the open chart goes back to the three. The card of a panel and the card of the open chart are drawn by the same code (`_CardHeader` and compact rows) so the hand-over between them is invisible. The Report button next to the periods turns the report on and off.
- **Scrobble graph**: one request per bar (the total of a one-entry page), plus one for the period before. 1 week is 7 daily bars, 1 month 10 bars of 3 days, 3 months 13 weeks, 6 months 13 fortnights, 1 year a bar for each calendar month of the last 365 days (the first and last cut to the year, so the bars add up to it) and all time one bar per year (at most 15). A custom range gets a bar a day up to 15 days, about 12 bars up to 100 days, a bar a month up to 15 months, a quarter up to about 5 years, then a year. The first and last bar are cut to the range.
- **Tags**: Last.fm's `user.getTopTags` only lists tags you have put on things yourself, which is usually nothing, so the cloud is made from your listening instead: the tags of the 30 artists you played most in the period (`artist.getTopTags`, kept for a month), each artist giving its plays to its top five tags in proportion to how strongly the tag is tied to it. Tags about the listener ("seen live", "favorites") are left out. A tag that is also a genre in the library opens that genre; the others open Last.fm's tag page.
- **Rows**: an artist, album or song that is in the library opens its page (a song plays, and the chart is the queue); the others open the Last.fm details. The "i" button always opens the details.
- **Report**: built from the same API, part by part (the top of the page, the counts and the three lists, one after the other; then the rest of it all at once, with a limit of five requests on their way; each part shows as soon as it is there, a part that fails is named and the others still show, a momentary Last.fm failure is tried again up to three times). The layout follows Last.fm's year-in-music page.
  - *Overview*: the scrobbles as one number with the change against the period before, and bars of every slice of the period next to the matching slice of the period before (the count above each, the time under it).
  - *Artists, albums, tracks*: how many were played (exact: Last.fm's own lists a thousand entries to a request, or the parts of a custom range added up) against the period before, the plays of the top 24 as little bars, the top entry, the next four, and **how much was new**. An entry is new when its plays of all time are its plays of the period, so none came before it (for a period that ended earlier, the plays since are taken off first); that needs the lists of all time, which are read once and kept for 12 hours.
  - *Did you know?*: the first track you scrobbled in the period, and the word most track titles share.
  - *When you listen* needs every scrobble of the period and of the one before it, 200 to a request. Up to 250 requests it starts by itself (a year of about 18,000 scrobbles is about 190, and takes a minute or two); beyond that "Read the scrobbles" says how many requests it is and starts on a click; it shows progress, can be cancelled, and retries a busy page. It gives the weekly scrobbles by weekday against the period before, the listening clock (24 wedges, midnight at the top), the busiest day and hour, the longest streak, the most active day and days with scrobbles (each against the period before), and a day-by-day grid for periods up to 400 days. Your local time zone is used.
  - *Top tags over time*: a stream graph of the five heaviest tags, slice by slice: the tags of the 20 most played artists of each slice, weighed by plays.
  - *Music ratio*: artists, albums and tracks played, each against the period before.
  - *Listening fingerprint*: five shares drawn as a radar chart. They are plain definitions: consistency (days with scrobbles out of all days), discovery rate (artists never played before the period), concentration (the share of scrobbles that went to your ten top artists), replay rate (the share of scrobbles that repeated a track) and variance (the share of the tag weight that is not on your top tag). Checked against Last.fm's own report for one account, the first four come out the same to the percent; variance does not, as Last.fm does not say how it counts it, and its global average is not in the API.
  - *Quick facts*: listening time (an estimate: scrobbles times the plays-weighted average length of your top 200 tracks, about 2% off Last.fm's own figure for one account), average scrobbles a day, longest streak, scrobbles in the most active day, loved tracks, days with scrobbles; each against the period before.
  - *Not available through the API*: the artist map (artists have no country), music by decade (albums have no release date), events, the mainstream score, leaderboards and Last.fm's global averages.
- **Caching**: the charts are kept for 10 minutes and the report for 3 hours (a custom range that ended before today, 30 days) in memory and on disk (`lastfm_charts.json`, `lastfm_report.json`, `lastfm_artist_tags.json`, `lastfm_stats.json`), so a page is there at once on the next start and offline. "Refresh" fetches everything again. The charts and the report are tied to the account: disconnecting forgets them.
- **Details** need only the API key. With a login they add your own scrobbles (the circle with your initial). Tags open Last.fm; the search button looks the name up in your library; the article opens up when tapped and folds back; a section folds up by its title. An artist's button opens a popup that lists its top tracks and albums and similar artists, a tab each, fetched when the tab is first shown (`artist.getTopTracks`, `artist.getTopAlbums`, `artist.getSimilar`); an album's button opens a popup with its tracks and lengths (from `album.getInfo`). Last.fm sends no pictures with an artist's top tracks, so a track the library lacks gets its cover from `track.getInfo` (`LastFm.trackCover`: three at a time, kept for the session, dropped when its row is gone).

### Look

- **Material 3 Expressive**, built by hand in `lib/ui/expressive.dart` because Flutter ships no Expressive widgets yet: spring motion tokens, an extended shape scale, emphasized type, pill buttons that squash when pressed, a connected button group, a play button that morphs from a circle to a rounded square, a wavy seek bar (it travels only while playing, 24 steps a second, stands still while the window is unfocused, and honors reduced motion), segmented settings lists, a morphing loading shape and a floating player dock.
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
| Esc | Clear the selection, else back |

**Left out on purpose:** Discord Rich Presence, a Plus subscription (and the Supabase login that goes with it), playlists, favorites, other languages (English only, American spelling).
**Not supported:** Windows, macOS and Android.

## Development

```bash
export PATH=$HOME/development/flutter/bin:$PATH
dart format lib test integration_test test_driver
flutter analyze
scripts/with-private-bus.sh flutter test   # 292 tests
```

- Run the tests inside a private D-Bus session: the MPRIS, portal and accent tests talk to a real D-Bus session. They must never run on your own session bus, or the real file chooser would open on your screen (those tests skip themselves without a private bus). `scripts/with-private-bus.sh COMMAND` is `dbus-run-session -- COMMAND` plus a cleanup step: `dbus-run-session` stops only the bus, so the services it started (`ksecretd`, `xdg-desktop-portal`) keep running and every plain run leaves a couple behind (about 25 MB each; a day of test runs piled up to over 100 of them). The script stops everything that carries the session's bus address when the command ends, and nothing else. `scripts/perf.sh` uses it too.
  If you ran plain `dbus-run-session` anyway, look for stray `ksecretd` and `xdg-desktop-portal` processes started long after your login (`ps -eo pid,etimes,comm | grep -E 'ksecretd|xdg-desktop'`), whose environment (`tr '\0' '\n' < /proc/PID/environ | grep DBUS_SESSION`) shows a `/tmp/dbus-…` address instead of your normal `/run/user/<uid>/bus`.
- Some tests copy a small sample library. `scripts/gen-test-music.sh` creates it in `./test-music` the first time it is needed (it needs `ffmpeg`).
- Two real-D-Bus tests (the file chooser and the accent portal) can fail under the load of a full parallel run, for example with "Too many open files" when the inotify instance limit (`fs.inotify.max_user_instances`, 128 by default) is used up next to a busy desktop. They pass when run alone; `flutter test --concurrency=3` keeps a full run clean.

### Performance

The goal is no frame over the 16.7 ms budget (60 fps) in any interaction. What keeps it there:

- Nothing that touches the disk or decodes pixels runs on the UI thread. Cover and artist-picture lookups, cover-palette extraction and tag reads go through `lib/core/io_pool.dart` (background isolates, three at a time, newest request first).
- Lists never rebuild what did not change. Sorted lists are memoized per library revision, a track row listens only to "is this the playing track", hidden pages stop rebuilding while Now playing is open, and the lyrics build a window around the current line instead of all lines.
- Font weights are laid out ahead of time (`lib/ui/warmup.dart`): the ones the first screen uses before it is drawn, the rest one at a time on a timer after the first frame, whenever no animation runs (not as an idle scheduler task: while an animation runs, Flutter re-posts a waiting idle task on every event-loop turn, and Now playing's endless animation once pinned the UI thread at 100%).
- Images decode into a few fixed size buckets, so resizing a grid or animating the sidebar never re-decodes covers.
- Charts and the report: what the library has for a chart's rows (a file to play, an album or artist page) comes from indexes built once per library revision (`Library.historyItems`, `artistNamed`, `albumOf`, `albumExactly`) instead of a scan of the whole library per row, and `norm` takes the cheap path for names with no accented letter. A chart's rows are built again only when the chart, the library or the rows' inputs change, not at every step of a load; the cards at rest are not rebuilt while one card grows. Every report card, the graph and the tag cloud paint on their own layer, and the painters repaint only when their data changed, so scrolling the report or a load going on in one card does not paint the rest again.
- Last.fm replies: a reply over 64 KB (a page of a thousand chart entries is some 800 KB) is read into JSON on a background isolate, the pages of a long list after the first are asked for three at a time, and no more than five bulk requests are on their way at once whatever asks for them (a report, a scan and the charts each work three at a time on their own); what the user waits for (details, signing in, scrobbling) is never held up behind them. The report shows its top parts one after the other and reads the rest, and every scrobble, at the same time. The chart cache is saved once for the parts that finish together, after the page has them, and the artists' tags only when they changed.

The goal at rest is to draw nothing: Impeller keeps no cached pictures between frames, so every frame redraws the whole window, and each frame costs GPU time whatever changed in it.

- The endless animations (the travelling seek wave and the drifting Now playing background) step together on one 24 fps clock (`slowClock` in `lib/ui/expressive.dart`) instead of every frame, and the clock stops while the window is unfocused or minimized; lyrics then jump to a new line instead of gliding. The background is drawn into an image a quarter of the window's size each way when it moves, and each frame shows that image scaled up.
- The seek row is rebuilt once a second (or on a seek or a pause), not on each of mpv's position reports; in between, the wave moves the bar on by the time since the last report. While the window is unfocused or minimized its time stands still too (a seek still shows), so a playing song draws nothing; it catches up when the window comes back.
- Measured off-screen at 60 Hz: paused in the library about 0 fps; playing 24 fps (about 5% GPU); Now playing while playing 24–29 fps (6–8%), paused 12 fps (3%), unfocused about 1 fps (0.3%) before the seek row stood still too.

Startup:

- Material's Linux text asks for Roboto and six fallback families, and the engine looks each one up for every weight; each lookup has fontconfig sort every installed font (about 50 ms per weight with ~800 fonts). After startup `fc-list` finds which of those families is installed (`lib/ui/ui_font.dart`); it is saved as `uiFontFamily` in `config.json` and asked for alone from the next start on.
- The lyrics index (every `.lrc`/`.txt` under the library and lyrics folders, with each `.lrc` header) is built on a background isolate with blocking reads: about 0.2 s for ~800 files instead of 4–5 s of awaiting each file from the UI isolate.

Measure it with the off-screen benchmark. It uses a private D-Bus session and a virtual KWin display (no window appears on your desktop), a copy of your library and a fake audio backend, so nothing plays:

```bash
scripts/perf.sh <label>                    # → build/perf-<label>.txt, screenshots in build/shots-<label>/
PERF_DPR=1.5 scripts/perf.sh <label>       # lay out at a typical HiDPI laptop size (1504×1002 logical)
PERF_SIZE=860x820 scripts/perf.sh <label>  # a narrow window
```

The last scenarios open Charts, a chart on its own, the details popup and the report against `integration_test/fake_lastfm_server.dart`, a stand-in for Last.fm on an isolate of its own (a big account's worth of replies, with names from your library; nothing leaves the machine). `PERF_CHARTS=0` leaves them out. Other switches: `PERF_CPU=slug,slug` (CPU samples per scenario), `PERF_TRACE=slug` (timeline), `PERF_NOWARM=1`, `HARMONY_IMPELLER=0` (Skia instead of Impeller). `scripts/trace_summary.py` summarizes a timeline. Do not run tests or the analyzer while it runs, and check the machine is quiet first: other load skews the numbers. It measures frame times, not idle cost: its test harness draws frames at the display's rate as soon as anything asks for one, so frames per second and GPU use at rest have to be measured on the real app. Environment variables the app itself reads: `HARMONY_DATA` (data folder), `HARMONY_WINDOW_SIZE` (`WxH`) and `HARMONY_HEADERBAR=1` (GTK header bar).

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
integration_test/, test_driver/, scripts/perf.sh   the off-screen frame-time benchmark (and its fake Last.fm)
packaging/       RPM spec
scripts/         install, RPM build, icon and sample-music generators
```

## Notes

- Last.fm credentials are stored in `~/.local/share/harmony/config.json` in plain text.
- MP3: the underlying tag reader reports album artist as track artist; the scanner reads raw ID3 frames to tell them apart.
- No license has been chosen for this project yet.
